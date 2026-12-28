//! Native source map index. Owns tokens, strings, and raw JSON in one arena.

const std = @import("std");
const ArenaAllocator = std.heap.ArenaAllocator;
const math = std.math;
const Allocator = std.mem.Allocator;
const MultiArrayList = std.MultiArrayList;
const testing = std.testing;

const testingx = @import("testingx");

const Token = @import("Token.zig");

const Index = @This();

const block_size: u32 = 64;

arena: ArenaAllocator,
tokens: MultiArrayList(Token) = .empty,
sources: []const ?[]const u8 = &.{},
names: []const []const u8 = &.{},
raw: []const u8 = &.{},
line_count: u32 = 1,
line_starts: []const u32 = &.{},
line_block_starts: []const u32 = &.{},
block_max: []const u32 = &.{},

pub fn init(gpa: Allocator) Index {
    return .{ .arena = .init(gpa) };
}

pub fn deinit(self: *Index) void {
    if (self.tokens.capacity > 0) self.tokens.deinit(self.arena.child_allocator);
    self.arena.deinit();
    self.* = undefined;
}

/// Allocator for data owned by this index's arena.
pub fn allocator(self: *Index) Allocator {
    return self.arena.allocator();
}

/// Allocator that backs this index's arena, for temporary allocations.
pub fn baseAllocator(self: *const Index) Allocator {
    return self.arena.child_allocator;
}

/// Build the per-line, per-block search metadata used by lookup.
pub fn buildSearchIndex(self: *Index, gpa: Allocator) !void {
    const lines = self.tokens.items(.dst_line);
    const columns = self.tokens.items(.dst_col);
    const line_count: usize = @intCast(self.line_count);
    const starts = try gpa.alloc(u32, line_count + 1);
    @memset(starts, 0);
    for (lines) |line| {
        starts[@as(usize, line) + 1] += 1;
    }
    var running: u32 = 0;
    for (starts[1..]) |*count| {
        running += count.*;
        count.* = running;
    }

    const line_blocks = try gpa.alloc(u32, line_count + 1);
    line_blocks[0] = 0;
    var total_blocks: u32 = 0;
    var line_number: u32 = 0;
    while (line_number < self.line_count) : (line_number += 1) {
        const line_index: usize = @intCast(line_number);
        const start = starts[line_index];
        const end = starts[line_index + 1];
        const blocks = (end - start + block_size - 1) / block_size;
        total_blocks += blocks;
        line_blocks[line_index + 1] = total_blocks;
    }

    const maxima = try gpa.alloc(u32, total_blocks);
    line_number = 0;
    while (line_number < self.line_count) : (line_number += 1) {
        const line_index: usize = @intCast(line_number);
        var position = starts[line_index];
        const end = starts[line_index + 1];
        var block_number = line_blocks[line_index];
        while (position < end) {
            const block_end = @min(position + block_size, end);
            maxima[@intCast(block_number)] = columns[@intCast(block_end - 1)];
            block_number += 1;
            position = block_end;
        }
    }

    self.line_starts = starts;
    self.line_block_starts = line_blocks;
    self.block_max = maxima;
}

/// Find the token at or before the generated position, or null when none exists.
pub fn lookup(self: *const Index, line: i64, column: i64) ?Token {
    if (line < 0 or column < 0) return null;
    if (line >= @as(i64, self.line_count)) return null;
    if (self.line_starts.len == 0) return null;

    const line_index: usize = @intCast(line);
    const start = self.line_starts[line_index];
    const end = self.line_starts[line_index + 1];
    if (start == end) return null;

    const columns = self.tokens.items(.dst_col);
    const target_col: u32 = if (column > math.maxInt(u32)) math.maxInt(u32) else @intCast(column);

    const block_start = self.line_block_starts[line_index];
    const block_end = self.line_block_starts[line_index + 1];
    var low = block_start;
    var high = block_end;
    while (low < high) {
        const middle = low + ((high - low) >> 1);
        if (self.block_max[@intCast(middle)] <= target_col) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    if (low == block_end) return self.tokens.get(@intCast(end - 1));

    const block_index = low - block_start;
    var position = start + block_index * block_size;
    const block_token_end = @min(position + block_size, end);
    const Vec = @Vector(16, u32);
    const target_vec: Vec = @splat(target_col);
    while (position + 16 <= block_token_end) : (position += 16) {
        const chunk: [16]u32 = columns[@intCast(position)..][0..16].*;
        const values: Vec = chunk;
        if (std.simd.firstTrue(values > target_vec)) |lane| {
            position += @intCast(lane);
            if (position == start) return null;
            return self.tokens.get(@intCast(position - 1));
        }
    }
    while (position < block_token_end) : (position += 1) {
        if (columns[@intCast(position)] > target_col) {
            if (position == start) return null;
            return self.tokens.get(@intCast(position - 1));
        }
    }
    return null;
}

fn setTokens(index: *Index, source: []const Token) !void {
    var list: MultiArrayList(Token) = .empty;
    for (source) |token| try list.append(index.baseAllocator(), token);
    index.tokens = list;
}

test "lookup finds the closest token on a line" {
    const tokens: [4]Token = .{
        .{ .dst_line = 0, .dst_col = 0, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 0, .dst_col = 5, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 1, .dst_col = 0, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 1, .dst_col = 12, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
    };
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    try setTokens(&index, &tokens);
    index.line_count = 2;
    try index.buildSearchIndex(index.allocator());

    try testing.expectEqual(@as(u32, 0), index.lookup(0, 4).?.dst_col);
    try testing.expectEqual(@as(u32, 5), index.lookup(0, 5).?.dst_col);
    try testing.expectEqual(@as(u32, 12), index.lookup(1, 100).?.dst_col);
    try testing.expect(index.lookup(2, 0) == null);
    try testing.expect(index.lookup(1, -1) == null);
}

test "lookup matches linear scan on random maps" {
    try testingx.check({}, expectLookupMatchesLinearScan, .{});
}

fn expectLookupMatchesLinearScan(_: void, gen: *testingx.Gen) anyerror!void {
    var tokens: [512]Token = undefined;
    var len: usize = 0;
    var line_count: u32 = 0;
    while (gen.more()) {
        const count = gen.intRangeAtMost(usize, 0, 200);
        var column = gen.intRangeAtMost(u32, 0, 8);
        var i: usize = 0;
        while (i < count and len < tokens.len) : (i += 1) {
            tokens[len] = .{
                .dst_line = line_count,
                .dst_col = column,
                .src_id = 0,
                .src_line = 0,
                .src_col = 0,
                .name_id = -1,
            };
            len += 1;
            column += gen.intRangeAtMost(u32, 1, 16);
        }
        line_count += 1;
    }

    var index: Index = .init(testing.allocator);
    defer index.deinit();
    try setTokens(&index, tokens[0..len]);
    index.line_count = line_count;
    try index.buildSearchIndex(index.allocator());

    var position: usize = 0;
    var line: u32 = 0;
    while (line < line_count) : (line += 1) {
        const line_start = position;
        while (position < len and tokens[position].dst_line == line) position += 1;
        const line_tokens = tokens[line_start..position];
        const last: u32 = if (line_tokens.len == 0) 0 else line_tokens[line_tokens.len - 1].dst_col;
        if (line_tokens.len != 0) {
            const first: u32 = line_tokens[0].dst_col;
            try expectLookupMatches(&index, line_tokens, line, @as(i64, first) - 1);
            try expectLookupMatches(&index, line_tokens, line, first);
        }
        try expectLookupMatches(&index, line_tokens, line, last);
        try expectLookupMatches(&index, line_tokens, line, @as(i64, last) + 1);
        while (gen.more()) {
            const target = gen.intRangeAtMost(i64, -1, @as(i64, last) + 2);
            try expectLookupMatches(&index, line_tokens, line, target);
        }
    }
}

fn expectLookupMatches(
    index: *const Index,
    line_tokens: []const Token,
    line: u32,
    column: i64,
) !void {
    var expected: ?Token = null;
    for (line_tokens) |token| {
        if (@as(i64, token.dst_col) <= column) expected = token;
    }
    const actual = index.lookup(line, column);
    try testing.expectEqual(expected, actual);
}

test "lookup matches linear scan across blocks" {
    var tokens: [100]Token = undefined;
    var position: u32 = 0;
    while (position < tokens.len) : (position += 1) {
        tokens[position] = .{
            .dst_line = 0,
            .dst_col = position * 3,
            .src_id = 0,
            .src_line = 0,
            .src_col = 0,
            .name_id = -1,
        };
    }
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    try setTokens(&index, &tokens);
    index.line_count = 1;
    try index.buildSearchIndex(index.allocator());

    const last_column: u32 = (tokens.len - 1) * 3;
    var target: u32 = 0;
    while (target <= last_column + 5) : (target += 1) {
        const expected = if (target >= last_column) last_column else (target / 3) * 3;
        const actual = index.lookup(0, target);
        try testing.expect(actual != null);
        try testing.expectEqual(expected, actual.?.dst_col);
    }
}
