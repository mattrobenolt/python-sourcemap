//! Test root for the native source map core.

test {
    _ = @import("Token.zig");
    _ = @import("Decoder.zig");
    _ = @import("Index.zig");
    _ = @import("Parser.zig");
}
