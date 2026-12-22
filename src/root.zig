//! Python bindings for the native source map core.

const py = @import("alloconda");

const Index = @import("Index.zig");
const Parser = @import("Parser.zig");
const Token = @import("Token.zig");

const decode_error = py.exception(
    "DecodeError",
    "Raised when a source map cannot be decoded.",
    .ValueError,
);
const json_error = py.exception(
    "JsonError",
    "Raised when a source map contains invalid JSON.",
    .ValueError,
);

const State = struct {
    index: Index,

    pub fn init(self: *State) void {
        self.index = .init(py.allocator);
    }

    pub fn deinit(self: *State) void {
        self.index.deinit();
        self.* = undefined;
    }
};

// ziglint-ignore: Z006
const SourceMapIndex = py.Class("SourceMapIndex", "Native source map index.", .{
    .__len__ = py.method(indexLen, .{ .doc = "Return the number of tokens." }),
    .lookup = py.method(indexLookup, .{
        .doc = "Find the token at or before a generated line and column.",
        .args = &.{ "line", "column" },
    }),
    .token = py.method(indexToken, .{
        .doc = "Return the token at an index as a tuple.",
        .args = &.{"index"},
    }),
    .sources = py.method(indexSources, .{ .doc = "Return the source paths." }),
    .line_index = py.method(indexLineIndex, .{ .doc = "Return token columns per generated line." }),
    .raw = py.method(indexRaw, .{ .doc = "Return the original JSON text." }),
}).withPayload(State);

// ziglint-ignore: Z006
pub const MODULE = py.module("Native source map decoding core.", .{
    .loads = py.function(loads, .{
        .doc = "Parse a source map JSON document into a SourceMapIndex.",
        .args = &.{"source"},
    }),
}).withTypes(.{ .SourceMapIndex = SourceMapIndex }).withExceptions(.{
    .DecodeError = decode_error,
    .JsonError = json_error,
});

fn loads(input: []const u8) !py.Object {
    const obj = try SourceMapIndex.new();
    errdefer obj.deinit();
    const state = try SourceMapIndex.payloadFrom(obj);
    Parser.parseInput(&state.index, input) catch |err| return raiseParse(err);
    return obj;
}

fn raiseParse(err: Parser.Error) py.PyError {
    return switch (err) {
        error.OutOfMemory => py.raise(.MemoryError, "out of memory"),
        error.InvalidJson => json_error.raise("invalid JSON in source map"),
        error.InvalidField => decode_error.raise("invalid field value in source map"),
        error.MissingField => decode_error.raise("missing required field in source map"),
        error.InvalidSection => decode_error.raise("invalid source map section"),
        error.UnsupportedSection => decode_error.raise("sections with a url are not supported"),
        error.InvalidCharacter => decode_error.raise("invalid character in mappings"),
        error.LeftoverVlq => decode_error.raise("leftover cur/shift in vlq decode"),
        error.InvalidSegment => decode_error.raise("invalid segment in mappings"),
        error.SourceOutOfRange => decode_error.raise("segment references source out of range"),
        error.NameOutOfRange => decode_error.raise("segment references name out of range"),
        error.NegativeOffset => decode_error.raise("segment has a negative offset"),
        error.OffsetOutOfRange => decode_error.raise("segment offset out of range"),
    };
}

fn indexLen(self: py.Object) !i64 {
    const state = try SourceMapIndex.payloadFrom(self);
    return @intCast(state.index.tokens.len);
}

fn indexLookup(self: py.Object, line: i64, column: i64) !py.Tuple {
    const state = try SourceMapIndex.payloadFrom(self);
    const token = state.index.lookup(line, column) orelse {
        return py.raise(.IndexError, "no token at position");
    };
    return tokenTuple(token, state.index.sources, state.index.names);
}

fn indexToken(self: py.Object, position: i64) !py.Tuple {
    const state = try SourceMapIndex.payloadFrom(self);
    const count: i64 = @intCast(state.index.tokens.len);
    if (position < 0 or position >= count) {
        return py.raise(.IndexError, "token index out of range");
    }
    return tokenTuple(
        state.index.tokens[@intCast(position)],
        state.index.sources,
        state.index.names,
    );
}

fn indexSources(self: py.Object) !py.List {
    const state = try SourceMapIndex.payloadFrom(self);
    const sources = state.index.sources;
    const count: u32 = @intCast(sources.len);
    var list: py.List = try .init(count);
    errdefer list.deinit();
    var i: u32 = 0;
    while (i < count) : (i += 1) {
        const index: usize = @intCast(i);
        try list.set(index, sources[index]);
    }
    return list;
}

fn indexLineIndex(self: py.Object) !py.List {
    const state = try SourceMapIndex.payloadFrom(self);
    const line_count = state.index.line_count;
    var outer: py.List = try .init(line_count);
    errdefer outer.deinit();

    var line: u32 = 0;
    while (line < line_count) : (line += 1) {
        var columns: py.List = try .init(0);
        errdefer columns.deinit();
        try outer.set(@intCast(line), columns);
        columns.deinit();
    }

    for (state.index.tokens) |token| {
        const line_obj = try outer.get(@intCast(token.dst_line));
        const columns: py.List = try .fromObject(line_obj);
        try columns.append(@as(i64, token.dst_col));
    }
    return outer;
}

fn indexRaw(self: py.Object) ![]const u8 {
    const state = try SourceMapIndex.payloadFrom(self);
    return state.index.raw;
}

fn tokenTuple(token: Token, sources: []const ?[]const u8, names: []const []const u8) !py.Tuple {
    var tuple: py.Tuple = try .init(6);
    errdefer tuple.deinit();
    try tuple.set(0, @as(i64, token.dst_line));
    try tuple.set(1, @as(i64, token.dst_col));
    try tuple.set(2, token.source(sources));
    try tuple.set(3, @as(i64, token.src_line));
    try tuple.set(4, @as(i64, token.src_col));
    try tuple.set(5, token.name(names));
    return tuple;
}
