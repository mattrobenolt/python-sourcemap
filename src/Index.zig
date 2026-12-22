//! Native source map index. Owns tokens, strings, and raw JSON in one arena.

const std = @import("std");
const ArenaAllocator = std.heap.ArenaAllocator;
const math = std.math;
const Allocator = std.mem.Allocator;
const MultiArrayList = std.MultiArrayList;
const testing = std.testing;

const Token = @import("Token.zig");

const Index = @This();

arena: ArenaAllocator,
tokens: MultiArrayList(Token).Slice = .empty,
sources: []const ?[]const u8 = &.{},
names: []const []const u8 = &.{},
raw: []const u8 = &.{},
line_count: u32 = 1,
line_starts: []const u32 = &.{},

pub fn init(gpa: Allocator) Index {
    return .{ .arena = .init(gpa) };
}

pub fn deinit(self: *Index) void {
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

/// Build the per-line token ranges used by lookup.
pub fn buildSearchIndex(self: *Index, gpa: Allocator) !void {
    const lines = self.tokens.items(.dst_line);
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
    self.line_starts = starts;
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
    var low = start;
    var high = end;
    while (low < high) {
        const middle = low + ((high - low) >> 1);
        if (columns[@intCast(middle)] <= target_col) {
            low = middle + 1;
        } else {
            high = middle;
        }
    }
    if (low == start) return null;
    return self.tokens.get(@intCast(low - 1));
}

fn setTokens(index: *Index, source: []const Token) !void {
    var list: MultiArrayList(Token) = .empty;
    for (source) |token| try list.append(index.allocator(), token);
    index.tokens = list.toOwnedSlice();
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

test "lookup matches linear scan" {
    const columns = [_]u32{ 0, 5, 10, 20 };
    const tokens = [_]Token{
        .{ .dst_line = 0, .dst_col = 0, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 0, .dst_col = 5, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 0, .dst_col = 10, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 0, .dst_col = 20, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
    };
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    try setTokens(&index, &tokens);
    index.line_count = 1;
    try index.buildSearchIndex(index.allocator());

    var target: u32 = 0;
    while (target <= 25) : (target += 1) {
        var expected: ?Token = null;
        for (columns, 0..) |column, i| {
            if (column <= target) expected = tokens[i];
        }
        const actual = index.lookup(0, target);
        if (expected == null) {
            try testing.expect(actual == null);
        } else {
            try testing.expectEqualDeep(expected, actual);
        }
    }
}
