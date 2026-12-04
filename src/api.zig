const lua = @import("lua.zig");
const events = @import("events.zig");

// each api/<group>.zig becomes zyringe.<group>, with its functions and nested groups
const zyringe = struct {
    pub const functions = .{
        .{ "listen", &events.listen },
    };
    pub const groups = .{
        .{ "modes", @import("api/modes.zig") },
        .{ "mouse", @import("api/mouse.zig") },
        .{ "keys", @import("api/keys.zig") },
        .{ "sys", @import("api/sys.zig") },
        .{ "game", @import("api/game.zig") },
    };
};

// makes require("zyringe") return the api
pub fn register(state: *lua.State) void {
    pushGroup(state, "zyringe", zyringe);
    lua.lua_getfield(state, lua.LUA_GLOBALSINDEX, "package");
    lua.lua_getfield(state, -1, "loaded");
    lua.lua_insert(state, -3);
    lua.pop(state, 1);
    lua.lua_setfield(state, -2, "zyringe");
    lua.pop(state, 1);
}

fn pushGroup(state: *lua.State, comptime path: [:0]const u8, comptime Group: type) void {
    const functions = if (@hasDecl(Group, "functions")) Group.functions else .{};
    const groups = if (@hasDecl(Group, "groups")) Group.groups else .{};
    lua.lua_createtable(state, 0, functions.len + groups.len);
    inline for (functions) |function| {
        // functions taking lua values zig can't convert are written as raw c functions
        const c_function: lua.CFn = if (@TypeOf(function[1]) == lua.CFn) function[1] else lua.wrap(path ++ "." ++ function[0], function[1]);
        lua.lua_pushcclosure(state, c_function, 0);
        lua.lua_setfield(state, -2, function[0]);
    }
    inline for (groups) |group| {
        pushGroup(state, path ++ "." ++ group[0], group[1]);
        lua.lua_setfield(state, -2, group[0]);
    }
}
