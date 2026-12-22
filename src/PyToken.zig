//! Python Token type backed by a native payload.

const std = @import("std");
const Allocator = std.mem.Allocator;

const py = @import("alloconda");

const State = struct {
    dst_line: i64 = 0,
    dst_col: i64 = 0,
    src: ?py.Object = null,
    src_line: i64 = 0,
    src_col: i64 = 0,
    name: ?py.Object = null,

    pub fn deinit(self: *State) void {
        self.clear();
        self.* = undefined;
    }

    pub fn traverse(self: *State, visit: py.c.visitproc, arg: ?*anyopaque) c_int {
        const visit_fn = visit orelse return 0;
        if (self.src) |obj| {
            const result = visit_fn(obj.ptr, arg);
            if (result != 0) return result;
        }
        if (self.name) |obj| {
            return visit_fn(obj.ptr, arg);
        }
        return 0;
    }

    pub fn clear(self: *State) void {
        const src = self.src;
        self.src = null;
        if (src) |obj| obj.deinit();
        const name = self.name;
        self.name = null;
        if (name) |obj| obj.deinit();
    }
};

// ziglint-ignore: Z006
pub const CLASS = py.Class("Token", "A Token represents one JavaScript symbol.", .{
    .__init__ = py.method(tokenInit, .{
        .args = &.{ "dst_line", "dst_col", "src", "src_line", "src_col", "name" },
    }),
    .__repr__ = py.method(tokenRepr, .{}),
    .__str__ = py.method(tokenStr, .{}),
    .__eq__ = py.method(tokenEq, .{}),
    .__ne__ = py.method(tokenNe, .{}),
    .dst_line = py.property(.{
        .doc = "Original line number.",
        .get = py.method(getDstLine, .{}),
        .set = py.method(setDstLine, .{}),
    }),
    .dst_col = py.property(.{
        .doc = "Original column number.",
        .get = py.method(getDstCol, .{}),
        .set = py.method(setDstCol, .{}),
    }),
    .src = py.property(.{
        .doc = "Source file name.",
        .get = py.method(getSrc, .{}),
        .set = py.method(setSrc, .{}),
    }),
    .src_line = py.property(.{
        .doc = "Source line number.",
        .get = py.method(getSrcLine, .{}),
        .set = py.method(setSrcLine, .{}),
    }),
    .src_col = py.property(.{
        .doc = "Source column number.",
        .get = py.method(getSrcCol, .{}),
        .set = py.method(setSrcCol, .{}),
    }),
    .name = py.property(.{
        .doc = "Name of the token.",
        .get = py.method(getName, .{}),
        .set = py.method(setName, .{}),
    }),
}).withPayload(State);

/// Construct a Token from borrowed source and name objects.
pub fn fromParts(
    dst_line: i64,
    dst_col: i64,
    src: ?py.Object,
    src_line: i64,
    src_col: i64,
    name: ?py.Object,
) !py.Object {
    const state: State = .{
        .dst_line = dst_line,
        .dst_col = dst_col,
        .src = if (src) |obj| obj.incref() else null,
        .src_line = src_line,
        .src_col = src_col,
        .name = if (name) |obj| obj.incref() else null,
    };
    errdefer {
        var cleanup = state;
        cleanup.deinit();
    }
    return CLASS.newWithPayload(state);
}

fn tokenInit(
    self: py.Object,
    dst_line: ?i64,
    dst_col: ?i64,
    src: ?py.Object,
    src_line: ?i64,
    src_col: ?i64,
    name: ?py.Object,
) !void {
    const state = try CLASS.payloadFrom(self);
    const new_src: ?py.Object = if (src) |obj| obj.incref() else null;
    const new_name: ?py.Object = if (name) |obj| obj.incref() else null;
    state.clear();
    state.dst_line = dst_line orelse 0;
    state.dst_col = dst_col orelse 0;
    state.src = new_src;
    state.src_line = src_line orelse 0;
    state.src_col = src_col orelse 0;
    state.name = new_name;
}

fn tokenStr(self: py.Object) !py.Object {
    const state = try CLASS.payloadFrom(self);
    const target: py.Object = if (state.name) |obj| obj else py.none();
    return target.str();
}

fn tokenRepr(self: py.Object) !py.Object {
    var arena = py.arenaAllocator();
    defer arena.deinit();
    const allocator = arena.allocator();
    const state = try CLASS.payloadFrom(self);
    const src_text = try reprText(allocator, state.src);
    const name_text = try reprText(allocator, state.name);
    const text = try allocator.print(
        "<Token: src={s} dst_line={d} dst_col={d} src_line={d} src_col={d} name={s}>",
        .{ src_text, state.dst_line, state.dst_col, state.src_line, state.src_col, name_text },
    );
    return .from(text);
}

fn tokenEq(self: py.Object, other: py.Object) !bool {
    const left = try CLASS.payloadFrom(self);
    const right = CLASS.payloadFrom(other) catch |err| switch (err) {
        error.PythonError => {
            py.ffi.PyErr.clear();
            return false;
        },
        error.OutOfMemory => return error.OutOfMemory,
    };
    if (left.dst_line != right.dst_line or
        left.dst_col != right.dst_col or
        left.src_line != right.src_line or
        left.src_col != right.src_col)
    {
        return false;
    }
    return (try objectEql(left.src, right.src)) and (try objectEql(left.name, right.name));
}

fn tokenNe(self: py.Object, other: py.Object) !bool {
    return !(try tokenEq(self, other));
}

fn getDstLine(self: py.Object) !i64 {
    return (try CLASS.payloadFrom(self)).dst_line;
}

fn setDstLine(self: py.Object, value: i64) !void {
    (try CLASS.payloadFrom(self)).dst_line = value;
}

fn getDstCol(self: py.Object) !i64 {
    return (try CLASS.payloadFrom(self)).dst_col;
}

fn setDstCol(self: py.Object, value: i64) !void {
    (try CLASS.payloadFrom(self)).dst_col = value;
}

fn getSrc(self: py.Object) !py.Object {
    const state = try CLASS.payloadFrom(self);
    const value: py.Object = if (state.src) |obj| obj else py.none();
    return value.incref();
}

fn setSrc(self: py.Object, value: ?py.Object) !void {
    const state = try CLASS.payloadFrom(self);
    const next: ?py.Object = if (value) |obj| obj.incref() else null;
    const previous = state.src;
    state.src = next;
    if (previous) |obj| obj.deinit();
}

fn getSrcLine(self: py.Object) !i64 {
    return (try CLASS.payloadFrom(self)).src_line;
}

fn setSrcLine(self: py.Object, value: i64) !void {
    (try CLASS.payloadFrom(self)).src_line = value;
}

fn getSrcCol(self: py.Object) !i64 {
    return (try CLASS.payloadFrom(self)).src_col;
}

fn setSrcCol(self: py.Object, value: i64) !void {
    (try CLASS.payloadFrom(self)).src_col = value;
}

fn getName(self: py.Object) !py.Object {
    const state = try CLASS.payloadFrom(self);
    const value: py.Object = if (state.name) |obj| obj else py.none();
    return value.incref();
}

fn setName(self: py.Object, value: ?py.Object) !void {
    const state = try CLASS.payloadFrom(self);
    const next: ?py.Object = if (value) |obj| obj.incref() else null;
    const previous = state.name;
    state.name = next;
    if (previous) |obj| obj.deinit();
}

fn reprText(allocator: Allocator, value: ?py.Object) ![]const u8 {
    const object = value orelse return "None";
    const repr_ptr = py.c.PyObject_Repr(object.ptr);
    if (repr_ptr == null) return error.PythonError;
    const repr: py.Object = .owned(@ptrCast(repr_ptr));
    defer repr.deinit();
    const slice = try repr.unicodeSlice();
    const text = try allocator.dupe(u8, slice);
    return text;
}

fn objectEql(left: ?py.Object, right: ?py.Object) !bool {
    if (left == null or right == null) return left == null and right == null;
    const result = py.c.PyObject_RichCompareBool(left.?.ptr, right.?.ptr, py.c.Py_EQ);
    if (result < 0) return error.PythonError;
    return result != 0;
}
