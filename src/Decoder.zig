//! VLQ decoder for the mappings field of a regular source map.
//! Derived from the Python decoder, which is based on martine/python-sourcemap.

const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

const Token = @import("Token.zig");

const Decoder = @This();

pub const Error = error{
    OutOfMemory,
    InvalidCharacter,
    LeftoverVlq,
    InvalidSegment,
    SourceOutOfRange,
    NameOutOfRange,
    NegativeOffset,
    OffsetOutOfRange,
};

const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const decode_table: [256]u8 = blk: {
    var table: [256]u8 = @splat(255);
    for (alphabet, 0..) |letter, i| table[letter] = @intCast(i);
    table[','] = 64;
    table[';'] = 65;
    break :blk table;
};

const max_u32: i64 = std.math.maxInt(u32);
const max_i32: i64 = std.math.maxInt(i32);

sources_len: u32,
names_len: u32,
dst_line: u32 = 0,
dst_col: i64 = 0,
src_id: i64 = 0,
src_line: i64 = 0,
src_col: i64 = 0,
name_id: i64 = 0,
fields: [5]i64 = @splat(0),
field_count: u16 = 0,
value: u64 = 0,
shift: u6 = 0,
line_count: u32 = 1,

pub fn init(sources_len: u32, names_len: u32) Decoder {
    return .{ .sources_len = sources_len, .names_len = names_len };
}

/// Decode mappings into tokens and return the number of generated lines.
pub fn decode(
    self: *Decoder,
    allocator: Allocator,
    mappings: []const u8,
    tokens: *ArrayList(Token),
) Error!u32 {
    for (mappings) |byte| {
        const code = decode_table[byte];
        if (code < 64) {
            try self.digit(code);
        } else if (code == 64 or code == 65) {
            try self.finishSegment(allocator, tokens);
            if (code == 65) try self.nextLine();
        } else {
            return error.InvalidCharacter;
        }
    }
    try self.finishSegment(allocator, tokens);
    return self.line_count;
}

fn digit(self: *Decoder, code: u8) Error!void {
    self.value |= @as(u64, code & 31) << self.shift;
    if (code & 32 != 0) {
        if (self.shift >= 55) return error.InvalidSegment;
        self.shift += 5;
        return;
    }

    const magnitude: i64 = @intCast(self.value >> 1);
    const signed: i64 = if (self.value & 1 != 0) -magnitude else magnitude;
    if (self.field_count < self.fields.len) {
        self.fields[self.field_count] = signed;
    }
    if (self.field_count < std.math.maxInt(u16)) self.field_count += 1;
    self.value = 0;
    self.shift = 0;
}

fn finishSegment(
    self: *Decoder,
    allocator: Allocator,
    tokens: *ArrayList(Token),
) Error!void {
    if (self.field_count == 0 and self.value == 0 and self.shift == 0) return;
    if (self.value != 0 or self.shift != 0) return error.LeftoverVlq;
    if (self.field_count > 1 and self.field_count < 4) return error.InvalidSegment;

    self.dst_col = try addChecked(self.dst_col, self.fields[0]);
    var src_id: i32 = -1;
    var name_id: i32 = -1;
    if (self.field_count > 1) {
        self.src_id = try addChecked(self.src_id, self.fields[1]);
        if (self.src_id < 0 or self.src_id >= self.sources_len) {
            return error.SourceOutOfRange;
        }
        if (self.src_id > max_i32) return error.OffsetOutOfRange;
        src_id = @intCast(self.src_id);
        self.src_line = try addChecked(self.src_line, self.fields[2]);
        self.src_col = try addChecked(self.src_col, self.fields[3]);
        if (self.field_count > 4) {
            self.name_id = try addChecked(self.name_id, self.fields[4]);
            if (self.name_id < 0 or self.name_id >= self.names_len) {
                return error.NameOutOfRange;
            }
            if (self.name_id > max_i32) return error.OffsetOutOfRange;
            name_id = @intCast(self.name_id);
        }
    }

    if (self.dst_col < 0 or self.src_line < 0 or self.src_col < 0) {
        return error.NegativeOffset;
    }
    if (self.dst_col > max_u32 or self.src_line > max_u32 or self.src_col > max_u32) {
        return error.OffsetOutOfRange;
    }

    const token: Token = .{
        .dst_line = self.dst_line,
        .dst_col = @intCast(self.dst_col),
        .src_id = src_id,
        .src_line = @intCast(self.src_line),
        .src_col = @intCast(self.src_col),
        .name_id = name_id,
    };
    try tokens.append(allocator, token);

    self.fields = @splat(0);
    self.field_count = 0;
}

fn nextLine(self: *Decoder) Error!void {
    if (self.dst_line == std.math.maxInt(u32)) return error.OffsetOutOfRange;
    if (self.line_count == std.math.maxInt(u32)) return error.OffsetOutOfRange;
    self.dst_line += 1;
    self.line_count += 1;
    self.dst_col = 0;
}

fn addChecked(left: i64, right: i64) Error!i64 {
    return std.math.add(i64, left, right) catch error.OffsetOutOfRange;
}

const testing = std.testing;

test "decode simple mappings" {
    var decoder: Decoder = .init(1, 0);
    var tokens: ArrayList(Token) = .empty;
    defer tokens.deinit(testing.allocator);

    const line_count = try decoder.decode(testing.allocator, "AAAA,KAAA;AAAA,KAAA", &tokens);
    try testing.expectEqual(@as(u32, 2), line_count);
    try testing.expectEqual(@as(usize, 4), tokens.items.len);

    const first = tokens.items[0];
    try testing.expectEqual(@as(u32, 0), first.dst_line);
    try testing.expectEqual(@as(u32, 0), first.dst_col);
    try testing.expectEqual(@as(i32, 0), first.src_id);
    try testing.expectEqual(@as(i32, -1), first.name_id);

    const fourth = tokens.items[3];
    try testing.expectEqual(@as(u32, 1), fourth.dst_line);
    try testing.expectEqual(@as(u32, 5), fourth.dst_col);
}

test "decode unmapped segment keeps original position" {
    var decoder: Decoder = .init(1, 1);
    var tokens: ArrayList(Token) = .empty;
    defer tokens.deinit(testing.allocator);

    _ = try decoder.decode(testing.allocator, "AAAA;A", &tokens);
    const unmapped = tokens.items[1];
    try testing.expectEqual(@as(i32, -1), unmapped.src_id);
    try testing.expectEqual(@as(i32, -1), unmapped.name_id);
    try testing.expectEqual(@as(u32, 0), unmapped.src_line);
}

test "decode rejects invalid mappings" {
    const Case = struct { []const u8, Decoder.Error };
    const cases = [_]Case{
        .{ "AA", error.InvalidSegment },
        .{ "D", error.NegativeOffset },
        .{ "g", error.LeftoverVlq },
        .{ "!", error.InvalidCharacter },
        .{ "AA,A", error.InvalidSegment },
    };
    for (cases) |case| {
        var decoder: Decoder = .init(1, 0);
        var tokens: ArrayList(Token) = .empty;
        defer tokens.deinit(testing.allocator);
        try testing.expectError(case[1], decoder.decode(
            testing.allocator,
            case[0],
            &tokens,
        ));
    }
}
