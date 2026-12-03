const input = @import("../input.zig");
const lua = @import("../lua.zig");

pub const functions = .{
    .{ "send", send },
    .{ "is_held", isHeld },
    .{ "layout", layout },
    .{ "rebinds", &rebinds },
};

fn send(name: []const u8) !void {
    input.send(try bind(name));
}

fn isHeld(name: []const u8) !bool {
    return input.isHeld(try bind(name));
}

fn layout(name: ?[]const u8) !void {
    try input.keymap.setLayout(name);
}

fn rebinds(l: *lua.State) callconv(.c) c_int {
    const t = lua.lua_type(l, 1);
    if (t == lua.LUA_TNIL or t == lua.LUA_TNONE) {
        input.rebinds.set(null);
        return 0;
    }
    if (t != lua.LUA_TTABLE) lua.raise(l, "zyringe.keys.rebinds: argument 1 should be a table or nil, got {s}", .{lua.typeName(l, 1)});
    var list: [input.rebinds.max_override]input.rebinds.Rebind = undefined;
    var n: usize = 0;
    lua.lua_pushnil(l);
    while (lua.lua_next(l, 1) != 0) : (lua.pop(l, 1)) {
        if (n == list.len) lua.raise(l, "zyringe.keys.rebinds: more than {d} rebinds", .{list.len});
        list[n] = .{ .from = rebindSide(l, -2), .to = rebindSide(l, -1) };
        n += 1;
    }
    input.rebinds.set(list[0..n]);
    return 0;
}

fn rebindSide(l: *lua.State, idx: c_int) input.Bind {
    if (lua.lua_type(l, idx) != lua.LUA_TSTRING) lua.raise(l, "zyringe.keys.rebinds: expected key names, got {s}", .{lua.typeName(l, idx)});
    const name = lua.toString(l, idx);
    return input.bind.fromName(name) orelse lua.raise(l, "zyringe.keys.rebinds: unknown key \"{s}\"", .{name});
}

fn bind(name: []const u8) !input.Bind {
    return input.bind.fromName(name) orelse error.@"unknown key";
}
