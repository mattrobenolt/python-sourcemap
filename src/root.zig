//! Python bindings for the native source map core.

const py = @import("alloconda");

const Index = @import("Index.zig");
const Parser = @import("Parser.zig");
const PyToken = @import("PyToken.zig");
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
    sources_cache: ?py.OwnedList = null,
    names_cache: ?py.OwnedList = null,

    pub fn init(self: *State) void {
        self.index = .init(py.allocator);
        self.sources_cache = null;
        self.names_cache = null;
    }

    pub fn deinit(self: *State) void {
        self.clear();
        self.index.deinit();
        self.* = undefined;
    }

    pub fn traverse(self: *State, visit: py.VisitProc, arg: py.VisitArg) c_int {
        const result = py.visitOptional(self.sources_cache, visit, arg);
        if (result != 0) return result;
        return py.visitOptional(self.names_cache, visit, arg);
    }

    pub fn clear(self: *State) void {
        py.clearOptional(&self.sources_cache);
        py.clearOptional(&self.names_cache);
    }

    fn sourcesList(self: *State) !py.List {
        if (self.sources_cache) |list| return list.borrow();
        const sources = self.index.sources;
        const count: u32 = @intCast(sources.len);
        var list: py.OwnedList = try .init(count);
        errdefer list.deinit();
        var i: u32 = 0;
        while (i < count) : (i += 1) {
            const position: usize = @intCast(i);
            try list.set(position, sources[position]);
        }
        const borrowed = list.borrow();
        self.sources_cache = list;
        return borrowed;
    }

    fn namesList(self: *State) !py.List {
        if (self.names_cache) |list| return list.borrow();
        const names = self.index.names;
        const count: u32 = @intCast(names.len);
        var list: py.OwnedList = try .init(count);
        errdefer list.deinit();
        var i: u32 = 0;
        while (i < count) : (i += 1) {
            const position: usize = @intCast(i);
            try list.set(position, names[position]);
        }
        const borrowed = list.borrow();
        self.names_cache = list;
        return borrowed;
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
        .doc = "Return the token at an index.",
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
}).withTypes(.{
    .SourceMapIndex = SourceMapIndex,
    .Token = PyToken.CLASS,
}).withExceptions(.{
    .DecodeError = decode_error,
    .JsonError = json_error,
});

fn loads(input: []const u8) !py.OwnedObject {
    const obj = try SourceMapIndex.new();
    errdefer obj.deinit();
    const state = try SourceMapIndex.payloadFrom(obj.borrow());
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

fn indexLen(state: *State) !i64 {
    return @intCast(state.index.tokens.len);
}

fn indexLookup(state: *State, line: i64, column: i64) !py.OwnedObject {
    const token = state.index.lookup(line, column) orelse {
        return py.raise(.IndexError, "no token at position");
    };
    return makeToken(state, token);
}

fn indexToken(state: *State, position: i64) !py.OwnedObject {
    const count: i64 = @intCast(state.index.tokens.len);
    if (position < 0 or position >= count) {
        return py.raise(.IndexError, "token index out of range");
    }
    return makeToken(state, state.index.tokens.get(@intCast(position)));
}

fn indexSources(state: *State) !py.OwnedObject {
    const list = try state.sourcesList();
    return list.intoObject();
}

fn indexLineIndex(state: *State) !py.OwnedObject {
    const line_count = state.index.line_count;
    var outer: py.OwnedList = try .init(line_count);
    errdefer outer.deinit();

    var line: u32 = 0;
    while (line < line_count) : (line += 1) {
        var columns: py.OwnedList = try .init(0);
        errdefer columns.deinit();
        try outer.set(@intCast(line), columns.borrow());
        columns.deinit();
    }

    const lines = state.index.tokens.items(.dst_line);
    const token_columns = state.index.tokens.items(.dst_col);
    for (lines, token_columns) |token_line, token_column| {
        const line_obj = try outer.get(@intCast(token_line));
        const columns: py.List = try .fromObject(line_obj);
        try columns.append(@as(i64, token_column));
    }
    return outer.intoObject();
}

fn indexRaw(state: *State) ![]const u8 {
    return state.index.raw;
}

fn makeToken(state: *State, token: Token) !py.OwnedObject {
    var src: ?py.Object = null;
    if (token.src_id >= 0) {
        const sources = try state.sourcesList();
        src = try sources.get(@intCast(token.src_id));
    }
    var name: ?py.Object = null;
    if (token.name_id >= 0) {
        const names = try state.namesList();
        name = try names.get(@intCast(token.name_id));
    }
    return PyToken.fromParts(
        @intCast(token.dst_line),
        @intCast(token.dst_col),
        src,
        @intCast(token.src_line),
        @intCast(token.src_col),
        name,
    );
}
