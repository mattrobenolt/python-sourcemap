//! One decoded mapping from generated position to original position.

const Token = @This();

dst_line: u32,
dst_col: u32,
src_id: i32,
src_line: u32,
src_col: u32,
name_id: i32,

/// Return the original source path, or null for an unmapped token.
pub fn source(self: *const Token, sources: []const ?[]const u8) ?[]const u8 {
    if (self.src_id < 0) return null;
    return sources[@intCast(self.src_id)];
}

/// Return the token name, or null when the token has no name.
pub fn name(self: *const Token, names: []const []const u8) ?[]const u8 {
    if (self.name_id < 0) return null;
    return names[@intCast(self.name_id)];
}
