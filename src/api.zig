const lua = @import("lua.zig");
const events = @import("events.zig");

// `zyringe.<group>.<name>`
// api/<group>.zig defines <name>(...)
// lua functions in `functions` and nested groups in `groups`
const zyringe = struct {
    pub const functions = .{
        .{ "listen", &events.listen },
    };
    pub const groups = .{
        .{ "modes", @import("api/modes.zig") },
        .{ "mouse", @import("api/mouse.zig") },
        .{ "keys", @import("api/keys.zig") },
        .{ "sys", @import("api/sys.zig") },
    };
};

// require("zyringe")
pub fn register(l: *lua.State) void {
    pushGroup(l, "zyringe", zyringe);
    lua.lua_getfield(l, lua.LUA_GLOBALSINDEX, "package");
    lua.lua_getfield(l, -1, "loaded");
    lua.lua_insert(l, -3);
    lua.pop(l, 1);
    lua.lua_setfield(l, -2, "zyringe");
    lua.pop(l, 1);
}

fn pushGroup(l: *lua.State, comptime path: [:0]const u8, comptime Group: type) void {
    const functions = if (@hasDecl(Group, "functions")) Group.functions else .{};
    const groups = if (@hasDecl(Group, "groups")) Group.groups else .{};
    lua.lua_createtable(l, 0, functions.len + groups.len);
    inline for (functions) |func| {
        // functions that have lua vals that zig can't handle are written as raw c functions
        const f: lua.CFn = if (@TypeOf(func[1]) == lua.CFn) func[1] else lua.wrap(path ++ "." ++ func[0], func[1]);
        lua.lua_pushcclosure(l, f, 0);
        lua.lua_setfield(l, -2, func[0]);
    }
    inline for (groups) |group| {
        pushGroup(l, path ++ "." ++ group[0], group[1]);
        lua.lua_setfield(l, -2, group[0]);
    }
}
