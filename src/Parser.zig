//! Streaming parser for regular and indexed source maps.

const std = @import("std");
const Scanner = std.json.Scanner;
const math = std.math;
const mem = std.mem;
const Allocator = mem.Allocator;
const stringToEnum = std.meta.stringToEnum;
const testing = std.testing;

const Decoder = @import("Decoder.zig");
const Index = @import("Index.zig");
const Token = @import("Token.zig");

const Parser = @This();

pub const Error = Decoder.Error || error{
    InvalidJson,
    InvalidField,
    MissingField,
    InvalidSection,
    UnsupportedSection,
};

const Offset = struct {
    line: u32,
    column: u32,
};

const Builder = struct {
    index: *Index,
    tokens: std.MultiArrayList(Token) = .empty,
    merged_sources: std.ArrayList(?[]const u8) = .empty,
    merged_names: std.ArrayList([]const u8) = .empty,
    sources: std.ArrayList(?[]const u8) = .empty,
    names: std.ArrayList([]const u8) = .empty,
    mappings: ?[]const u8 = null,
    source_root: ?[]const u8 = null,
    has_sources: bool = false,
    has_sections: bool = false,
    line_count: u32 = 1,
    previous_offset: ?Offset = null,

    fn finish(self: *Builder) Error!void {
        if (self.has_sections) {
            self.index.sources = self.merged_sources.items;
            self.index.names = self.merged_names.items;
            self.index.line_count = if (self.previous_offset == null) 0 else self.line_count;
            self.index.tokens = self.tokens;
            self.tokens = .empty;
            try self.index.buildSearchIndex(self.allocator());
            return;
        }

        const mappings = self.mappings orelse return error.MissingField;
        if (!self.has_sources) return error.MissingField;
        const arena = self.allocator();
        try resolveSources(arena, self.sources.items, self.source_root);

        self.index.sources = self.sources.items;
        self.index.names = self.names.items;
        var decoder: Decoder = .init(
            @intCast(self.sources.items.len),
            @intCast(self.names.items.len),
        );
        self.index.line_count = try decoder.decode(
            self.index.baseAllocator(),
            mappings,
            &self.tokens,
        );
        self.index.tokens = self.tokens;
        self.tokens = .empty;
        try self.index.buildSearchIndex(self.allocator());
    }

    fn deinit(self: *Builder) void {
        if (self.tokens.capacity > 0) self.tokens.deinit(self.index.baseAllocator());
        self.tokens = .empty;
        self.* = undefined;
    }

    fn allocator(self: *Builder) Allocator {
        return self.index.allocator();
    }
};

scanner: Scanner,

pub fn init(allocator: Allocator, input: []const u8) Parser {
    return .{ .scanner = .initCompleteInput(allocator, input) };
}

pub fn deinit(self: *Parser) void {
    self.scanner.deinit();
    self.* = undefined;
}

/// Parse a source map JSON document into a native index.
pub fn parseInput(index: *Index, input: []const u8) Error!void {
    const arena = index.allocator();
    index.raw = try arena.dupe(u8, input);
    var parser: Parser = .init(index.baseAllocator(), index.raw);
    defer parser.deinit();
    try parser.parseMap(index);
    try parser.expectEnd();
}

fn parseMap(self: *Parser, index: *Index) Error!void {
    var builder: Builder = .{ .index = index };
    errdefer builder.deinit();
    try self.expectToken(builder.allocator(), .object_begin);

    while (true) {
        const token = try self.nextToken(builder.allocator());
        switch (token) {
            .object_end => break,
            .string => |key| try self.parseMapField(&builder, key),
            .allocated_string => |key| try self.parseMapField(&builder, key),
            else => return error.InvalidJson,
        }
    }
    try builder.finish();
}

fn parseMapField(self: *Parser, builder: *Builder, key: []const u8) Error!void {
    switch (stringToEnum(enum {
        mappings,
        sources,
        names,
        sourceRoot,
        sections,
    }, key) orelse return self.skipValue()) {
        .mappings => builder.mappings = try self.nextString(builder.allocator()),
        .sources => try self.parseSources(builder),
        .names => try self.parseNames(builder),
        .sourceRoot => builder.source_root = try self.nextString(builder.allocator()),
        .sections => {
            builder.has_sections = true;
            try self.parseSections(builder);
        },
    }
}

fn parseSources(self: *Parser, builder: *Builder) Error!void {
    builder.sources = .empty;
    builder.has_sources = true;
    try self.expectToken(builder.allocator(), .array_begin);
    while (true) {
        const token = try self.nextToken(builder.allocator());
        switch (token) {
            .array_end => break,
            .string => |value| try builder.sources.append(builder.allocator(), value),
            .allocated_string => |value| try builder.sources.append(builder.allocator(), value),
            .null => try builder.sources.append(builder.allocator(), null),
            else => return error.InvalidField,
        }
    }
}

fn parseNames(self: *Parser, builder: *Builder) Error!void {
    builder.names = .empty;
    try self.expectToken(builder.allocator(), .array_begin);
    while (true) {
        const token = try self.nextToken(builder.allocator());
        switch (token) {
            .array_end => break,
            .string => |value| try builder.names.append(builder.allocator(), value),
            .allocated_string => |value| try builder.names.append(builder.allocator(), value),
            else => return error.InvalidField,
        }
    }
}

fn parseSections(self: *Parser, builder: *Builder) Error!void {
    try self.expectToken(builder.allocator(), .array_begin);
    while (true) {
        const token = try self.nextToken(builder.allocator());
        switch (token) {
            .array_end => break,
            .object_begin => try self.parseSection(builder),
            else => return error.InvalidJson,
        }
    }
}

fn parseSection(self: *Parser, builder: *Builder) Error!void {
    var offset_line: ?u32 = null;
    var offset_column: ?u32 = null;
    var has_map = false;
    var has_url = false;
    var section: Index = .init(builder.index.baseAllocator());
    defer section.deinit();

    while (true) {
        const token = try self.nextToken(builder.allocator());
        switch (token) {
            .object_end => break,
            .string => |key| try self.parseSectionField(
                builder,
                &section,
                &offset_line,
                &offset_column,
                &has_map,
                &has_url,
                key,
            ),
            .allocated_string => |key| try self.parseSectionField(
                builder,
                &section,
                &offset_line,
                &offset_column,
                &has_map,
                &has_url,
                key,
            ),
            else => return error.InvalidJson,
        }
    }

    if (!has_map) return if (has_url) error.UnsupportedSection else error.InvalidSection;
    const offset: Offset = .{
        .line = offset_line orelse return error.InvalidSection,
        .column = offset_column orelse return error.InvalidSection,
    };
    try mergeSection(builder, &section, offset);
}

fn parseSectionField(
    self: *Parser,
    builder: *Builder,
    section: *Index,
    offset_line: *?u32,
    offset_column: *?u32,
    has_map: *bool,
    has_url: *bool,
    key: []const u8,
) Error!void {
    switch (stringToEnum(enum { offset, map, url }, key) orelse return self.skipValue()) {
        .offset => {
            const offset = try self.parseOffset(builder.allocator());
            offset_line.* = offset.line;
            offset_column.* = offset.column;
        },
        .map => {
            has_map.* = true;
            try self.parseMap(section);
        },
        .url => {
            has_url.* = true;
            try self.skipValue();
        },
    }
}

fn parseOffset(self: *Parser, arena: Allocator) Error!Offset {
    try self.expectToken(arena, .object_begin);
    var line: ?u32 = null;
    var column: ?u32 = null;
    while (true) {
        const token = try self.nextToken(arena);
        switch (token) {
            .object_end => break,
            .string => |key| try self.parseOffsetField(&line, &column, arena, key),
            .allocated_string => |key| try self.parseOffsetField(&line, &column, arena, key),
            else => return error.InvalidJson,
        }
    }
    return .{
        .line = line orelse return error.InvalidSection,
        .column = column orelse return error.InvalidSection,
    };
}

fn parseOffsetField(
    self: *Parser,
    line: *?u32,
    column: *?u32,
    arena: Allocator,
    key: []const u8,
) Error!void {
    switch (stringToEnum(enum { line, column }, key) orelse return self.skipValue()) {
        .line => line.* = try self.nextU32(arena),
        .column => column.* = try self.nextU32(arena),
    }
}

fn mergeSection(builder: *Builder, section: *Index, offset: Offset) Error!void {
    try checkSectionOrder(builder, offset);
    builder.previous_offset = offset;

    const arena = builder.allocator();
    var source_map: std.ArrayList(i32) = .empty;
    for (section.sources) |source| {
        try source_map.append(arena, try mergeSource(builder, source));
    }

    const name_offset: i64 = @intCast(builder.merged_names.items.len);
    for (section.names) |name| {
        try builder.merged_names.append(arena, try arena.dupe(u8, name));
    }

    var token_number: u32 = 0;
    const token_count: u32 = @intCast(section.tokens.len);
    while (token_number < token_count) : (token_number += 1) {
        const token = section.tokens.get(@intCast(token_number));
        try appendOffsetToken(builder, token, offset, source_map.items, name_offset);
    }

    const needed: i64 = @as(i64, offset.line) + @as(i64, section.line_count);
    if (needed > math.maxInt(u32)) return error.OffsetOutOfRange;
    const needed_u32: u32 = @intCast(needed);
    builder.line_count = @max(builder.line_count, needed_u32);
}

fn checkSectionOrder(builder: *Builder, offset: Offset) Error!void {
    if (builder.previous_offset) |previous| {
        if (offset.line < previous.line or
            (offset.line == previous.line and offset.column <= previous.column))
        {
            return error.InvalidSection;
        }
    }
    if (builder.tokens.len > 0) {
        const last = builder.tokens.get(builder.tokens.len - 1);
        if (last.dst_line > offset.line or
            (last.dst_line == offset.line and last.dst_col >= offset.column))
        {
            return error.InvalidSection;
        }
    }
}

fn mergeSource(builder: *Builder, source: ?[]const u8) Error!i32 {
    for (builder.merged_sources.items, 0..) |existing, position| {
        if (optionalEql(existing, source)) return @intCast(position);
    }
    const copied: ?[]const u8 = if (source) |value|
        try builder.allocator().dupe(u8, value)
    else
        null;
    if (builder.merged_sources.items.len > math.maxInt(i32)) return error.OffsetOutOfRange;
    const position: i32 = @intCast(builder.merged_sources.items.len);
    try builder.merged_sources.append(builder.allocator(), copied);
    return position;
}

fn appendOffsetToken(
    builder: *Builder,
    token: Token,
    offset: Offset,
    source_map: []const i32,
    name_offset: i64,
) Error!void {
    const line_value: i64 = @as(i64, token.dst_line) + @as(i64, offset.line);
    if (line_value > math.maxInt(u32)) return error.OffsetOutOfRange;
    var col_value: i64 = token.dst_col;
    if (token.dst_line == 0) col_value += offset.column;
    if (col_value > math.maxInt(u32)) return error.OffsetOutOfRange;

    const src_id: i32 = if (token.src_id >= 0)
        source_map[@intCast(token.src_id)]
    else
        -1;
    var name_id: i32 = -1;
    if (token.name_id >= 0) {
        const mapped: i64 = @as(i64, token.name_id) + name_offset;
        if (mapped > math.maxInt(i32)) return error.OffsetOutOfRange;
        name_id = @intCast(mapped);
    }

    try builder.tokens.append(builder.index.baseAllocator(), .{
        .dst_line = @intCast(line_value),
        .dst_col = @intCast(col_value),
        .src_id = src_id,
        .src_line = token.src_line,
        .src_col = token.src_col,
        .name_id = name_id,
    });
}

fn resolveSources(
    arena: Allocator,
    sources: []?[]const u8,
    source_root: ?[]const u8,
) Error!void {
    const root = source_root orelse return;
    for (sources) |*source| {
        if (source.*) |value| {
            source.* = try joinSource(arena, root, value);
        }
    }
}

fn joinSource(arena: Allocator, root: []const u8, source: []const u8) Error![]const u8 {
    if (root.len == 0) return source;
    if (source.len > 0 and source[0] == '/') return source;
    const separator: []const u8 = if (root[root.len - 1] == '/') "" else "/";
    const joined = try arena.alloc(u8, root.len + separator.len + source.len);
    @memcpy(joined[0..root.len], root);
    @memcpy(joined[root.len .. root.len + separator.len], separator);
    @memcpy(joined[root.len + separator.len ..], source);
    return joined;
}

fn nextToken(self: *Parser, allocator: Allocator) Error!Scanner.Token {
    return self.scanner.nextAllocMax(
        allocator,
        .alloc_if_needed,
        math.maxInt(u32),
    ) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.SyntaxError,
        error.UnexpectedEndOfInput,
        error.ValueTooLong,
        => error.InvalidJson,
    };
}

fn nextString(self: *Parser, allocator: Allocator) Error![]const u8 {
    return switch (try self.nextToken(allocator)) {
        .string => |value| value,
        .allocated_string => |value| value,
        else => error.InvalidField,
    };
}

fn nextU32(self: *Parser, allocator: Allocator) Error!u32 {
    const token = try self.nextToken(allocator);
    const text: []const u8 = switch (token) {
        .number => |value| value,
        .allocated_number => |value| value,
        else => return error.InvalidField,
    };
    const value = std.fmt.parseInt(i64, text, 10) catch return error.InvalidField;
    if (value < 0 or value > math.maxInt(u32)) return error.InvalidField;
    return @intCast(value);
}

fn expectToken(self: *Parser, allocator: Allocator, expected: Scanner.TokenType) Error!void {
    const token = try self.nextToken(allocator);
    const actual: Scanner.TokenType = switch (token) {
        .object_begin => .object_begin,
        .object_end => .object_end,
        .array_begin => .array_begin,
        .array_end => .array_end,
        .true => .true,
        .false => .false,
        .null => .null,
        .number, .allocated_number => .number,
        .string, .allocated_string => .string,
        .end_of_document => .end_of_document,
        .partial_number,
        .partial_string,
        .partial_string_escaped_1,
        .partial_string_escaped_2,
        .partial_string_escaped_3,
        .partial_string_escaped_4,
        => unreachable,
    };
    if (actual != expected) return error.InvalidJson;
}

fn skipValue(self: *Parser) Error!void {
    self.scanner.skipValue() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SyntaxError, error.UnexpectedEndOfInput => return error.InvalidJson,
    };
}

fn expectEnd(self: *Parser) Error!void {
    const token = self.scanner.next() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.SyntaxError, error.UnexpectedEndOfInput, error.BufferUnderrun => {
            return error.InvalidJson;
        },
    };
    if (token != .end_of_document) return error.InvalidJson;
}

fn optionalEql(left: ?[]const u8, right: ?[]const u8) bool {
    if (left == null and right == null) return true;
    if (left == null or right == null) return false;
    return mem.eql(u8, left.?, right.?);
}

test "parse regular map without names" {
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    const input =
        \\{"version":3,"sources":["a.js"],"mappings":"AAAA"}
    ;
    try Parser.parseInput(&index, input);

    try testing.expectEqual(@as(usize, 1), index.tokens.len);
    try testing.expectEqual(@as(u32, 1), index.line_count);
    try testing.expectEqual(@as(usize, 1), index.sources.len);
    try testing.expectEqual(@as(usize, 0), index.names.len);
    try testing.expect(index.lookup(0, 0) != null);
}

test "parse sourceRoot and skip unknown fields" {
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    const input =
        \\{"version":3,"sourceRoot":"src","sources":["a.js","/b.js"],
        \\"sourcesContent":["ignored content"],"ignoreList":[0],
        \\"names":[],"mappings":"AAAA"}
    ;
    try Parser.parseInput(&index, input);

    try testing.expectEqualStrings("src/a.js", index.sources[0].?);
    try testing.expectEqualStrings("/b.js", index.sources[1].?);
}

test "parse escaped mappings string" {
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    const input =
        \\{"version":3,"sources":["a.js"],"mappings":"AAAA\u002cKAAA"}
    ;
    try Parser.parseInput(&index, input);

    try testing.expectEqual(@as(usize, 2), index.tokens.len);
    try testing.expectEqual(@as(u32, 5), index.tokens.get(1).dst_col);
}

test "parse sections with offsets and names" {
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    const input =
        \\{"version":3,"sections":[
        \\{"offset":{"line":0,"column":0},
        \\ "map":{"version":3,"sources":["a.js"],"names":["first"],"mappings":"AAAAA"}},
        \\{"offset":{"line":1,"column":4},
        \\ "map":{"version":3,"sources":["a.js","b.js"],"names":["second"],"mappings":"ACAAA"}}
        \\]}
    ;
    try Parser.parseInput(&index, input);

    try testing.expectEqual(@as(usize, 2), index.tokens.len);
    try testing.expectEqual(@as(u32, 2), index.line_count);
    try testing.expectEqual(@as(usize, 2), index.sources.len);

    const token = index.lookup(1, 10).?;
    try testing.expectEqual(@as(u32, 1), token.dst_line);
    try testing.expectEqual(@as(u32, 4), token.dst_col);
    try testing.expectEqualStrings("b.js", token.source(index.sources).?);
    try testing.expectEqualStrings("second", token.name(index.names).?);
}

test "parse rejects invalid sections and json" {
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    const url_section =
        \\{"version":3,"sections":[{"offset":{"line":0,"column":0},"url":"a.map"}]}
    ;
    try testing.expectError(error.UnsupportedSection, Parser.parseInput(&index, url_section));
    try testing.expectError(error.InvalidJson, Parser.parseInput(&index, "not json"));
}
