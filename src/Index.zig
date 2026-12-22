//! Native source map index. Owns tokens, strings, and raw JSON in one arena.

const std = @import("std");
const ArenaAllocator = std.heap.ArenaAllocator;
const Allocator = std.mem.Allocator;

const Token = @import("Token.zig");

const Index = @This();

arena: ArenaAllocator,
tokens: []const Token = &.{},
sources: []const ?[]const u8 = &.{},
names: []const []const u8 = &.{},
raw: []const u8 = &.{},
line_count: u32 = 1,

pub fn init(allocator: Allocator) Index {
    return .{ .arena = .init(allocator) };
}

pub fn deinit(self: *Index) void {
    self.arena.deinit();
    self.* = undefined;
}

/// Find the token at or before the generated position, or null when none exists.
pub fn lookup(self: *const Index, line: i64, column: i64) ?Token {
    if (line < 0 or column < 0) return null;
    if (line > std.math.maxInt(u32) or column > std.math.maxInt(u32)) return null;

    const target_line: u32 = @intCast(line);
    const target_col: u32 = @intCast(column);
    var low: u32 = 0;
    var high: u32 = @intCast(self.tokens.len);
    while (low < high) {
        const middle = low + (high - low) / 2;
        const token = self.tokens[@intCast(middle)];
        if (token.dst_line < target_line or
            (token.dst_line == target_line and token.dst_col <= target_col))
        {
            low = middle + 1;
        } else {
            high = middle;
        }
    }

    if (low == 0) return null;
    const token = self.tokens[@intCast(low - 1)];
    return if (token.dst_line == target_line) token else null;
}

const testing = std.testing;

test "lookup finds the closest token on a line" {
    const tokens: [4]Token = .{
        .{ .dst_line = 0, .dst_col = 0, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 0, .dst_col = 5, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 1, .dst_col = 0, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
        .{ .dst_line = 1, .dst_col = 12, .src_id = 0, .src_line = 0, .src_col = 0, .name_id = -1 },
    };
    var index: Index = .init(testing.allocator);
    defer index.deinit();
    index.tokens = &tokens;

    try testing.expectEqual(@as(u32, 0), index.lookup(0, 4).?.dst_col);
    try testing.expectEqual(@as(u32, 5), index.lookup(0, 5).?.dst_col);
    try testing.expectEqual(@as(u32, 12), index.lookup(1, 100).?.dst_col);
    try testing.expect(index.lookup(2, 0) == null);
    try testing.expect(index.lookup(1, -1) == null);
}
