//! Python Token type backed by a native payload.

const std = @import("std");
const Allocator = std.mem.Allocator;

const py = @import("alloconda");

const State = struct {
    dst_line: i64 = 0,
    dst_col: i64 = 0,
    src: ?py.OwnedObject = null,
    src_line: i64 = 0,
    src_col: i64 = 0,
    name: ?py.OwnedObject = null,

    pub fn deinit(self: *State) void {
        self.clear();
        self.* = undefined;
    }

    pub fn traverse(self: *State, visit: py.VisitProc, arg: py.VisitArg) c_int {
        const result = py.visitOptional(self.src, visit, arg);
        if (result != 0) return result;
        return py.visitOptional(self.name, visit, arg);
    }

    pub fn clear(self: *State) void {
        py.clearOptional(&self.src);
        py.clearOptional(&self.name);
    }
};

// ziglint-ignore: Z006
pub const CLASS = py.Class("Token", "A Token represents one JavaScript symbol.", .{
    .__init__ = py.method(tokenInit, .{
        .args = &.{ "dst_line", "dst_col", "src", "src_line", "src_col", "name" },
        .defaults = &.{
            py.default(0),
            py.default(0),
            py.default(""),
            py.default(0),
            py.default(0),
            py.default(null),
        },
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
}).withNoDict().withPayload(State);

/// Construct a Token from borrowed source and name objects.
pub fn fromParts(
    dst_line: i64,
    dst_col: i64,
    src: ?py.Object,
    src_line: i64,
    src_col: i64,
    name: ?py.Object,
) !py.OwnedObject {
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
    state: *State,
    dst_line: i64,
    dst_col: i64,
    src: ?py.Object,
    src_line: i64,
    src_col: i64,
    name: ?py.Object,
) !void {
    const new_src: ?py.OwnedObject = if (src) |obj| obj.incref() else null;
    const new_name: ?py.OwnedObject = if (name) |obj| obj.incref() else null;
    state.clear();
    state.dst_line = dst_line;
    state.dst_col = dst_col;
    state.src = new_src;
    state.src_line = src_line;
    state.src_col = src_col;
    state.name = new_name;
}

fn tokenStr(state: *State) !py.OwnedObject {
    const target: py.Object = if (state.name) |obj| obj.borrow() else py.none();
    return target.str();
}

fn tokenRepr(state: *State) !py.OwnedObject {
    var arena = py.arenaAllocator();
    defer arena.deinit();
    const allocator = arena.allocator();
    const src_text = try reprText(allocator, state.src);
    const name_text = try reprText(allocator, state.name);
    const text = try allocator.print(
        "<Token: src={s} dst_line={d} dst_col={d} src_line={d} src_col={d} name={s}>",
        .{ src_text, state.dst_line, state.dst_col, state.src_line, state.src_col, name_text },
    );
    return .from(text);
}

fn tokenEq(state: *State, other: py.Object) !?bool {
    const right = CLASS.payloadFromOrNull(other) orelse return null;
    if (state.dst_line != right.dst_line or
        state.dst_col != right.dst_col or
        state.src_line != right.src_line or
        state.src_col != right.src_col)
    {
        return false;
    }
    return (try objectEql(state.src, right.src)) and (try objectEql(state.name, right.name));
}

fn tokenNe(state: *State, other: py.Object) !?bool {
    const equal = try tokenEq(state, other);
    if (equal) |value| return !value;
    return null;
}

fn getDstLine(state: *State) !i64 {
    return state.dst_line;
}

fn setDstLine(state: *State, value: i64) !void {
    state.dst_line = value;
}

fn getDstCol(state: *State) !i64 {
    return state.dst_col;
}

fn setDstCol(state: *State, value: i64) !void {
    state.dst_col = value;
}

fn getSrc(state: *State) !py.OwnedObject {
    const value: py.Object = if (state.src) |obj| obj.borrow() else py.none();
    return value.incref();
}

fn setSrc(state: *State, value: ?py.Object) !void {
    const next: ?py.OwnedObject = if (value) |obj| obj.incref() else null;
    py.clearOptional(&state.src);
    state.src = next;
}

fn getSrcLine(state: *State) !i64 {
    return state.src_line;
}

fn setSrcLine(state: *State, value: i64) !void {
    state.src_line = value;
}

fn getSrcCol(state: *State) !i64 {
    return state.src_col;
}

fn setSrcCol(state: *State, value: i64) !void {
    state.src_col = value;
}

fn getName(state: *State) !py.OwnedObject {
    const value: py.Object = if (state.name) |obj| obj.borrow() else py.none();
    return value.incref();
}

fn setName(state: *State, value: ?py.Object) !void {
    const next: ?py.OwnedObject = if (value) |obj| obj.incref() else null;
    py.clearOptional(&state.name);
    state.name = next;
}

fn reprText(allocator: Allocator, value: ?py.OwnedObject) ![]const u8 {
    const object = value orelse return "None";
    const repr = try object.repr();
    defer repr.deinit();
    const slice = try repr.unicodeSlice();
    const text = try allocator.dupe(u8, slice);
    return text;
}

fn objectEql(left: ?py.OwnedObject, right: ?py.OwnedObject) !bool {
    if (left == null or right == null) return left == null and right == null;
    return left.?.borrow().equals(right.?.borrow());
}
