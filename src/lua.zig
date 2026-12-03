const std = @import("std");
const main = @import("main.zig");
const hooks = @import("hooks.zig");

pub const LUA_TNONE = -1;
pub const LUA_TNIL = 0;
pub const LUA_TBOOLEAN = 1;
pub const LUA_TNUMBER = 3;
pub const LUA_TSTRING = 4;
pub const LUA_TTABLE = 5;
pub const LUA_TFUNCTION = 6;
pub const LUA_REGISTRYINDEX = -10000;
pub const LUA_GLOBALSINDEX = -10002;

// HACK: loaded at runtime so luajit isn't needed during build, and it's non-fatal if it's missing
const lib_name = "libluajit-5.1.so.2";

pub const State = opaque {};
pub const CFn = *const fn (*State) callconv(.c) c_int;

pub var luaL_newstate: *const fn () callconv(.c) ?*State = undefined;
pub var luaL_openlibs: *const fn (*State) callconv(.c) void = undefined;
pub var luaL_loadfile: *const fn (*State, [*:0]const u8) callconv(.c) c_int = undefined;
pub var lua_close: *const fn (*State) callconv(.c) void = undefined;
pub var lua_pcall: *const fn (*State, c_int, c_int, c_int) callconv(.c) c_int = undefined;
pub var lua_settop: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var lua_type: *const fn (*State, c_int) callconv(.c) c_int = undefined;
pub var lua_tonumber: *const fn (*State, c_int) callconv(.c) f64 = undefined;
pub var lua_tolstring: *const fn (*State, c_int, ?*usize) callconv(.c) ?[*]const u8 = undefined;
pub var lua_getfield: *const fn (*State, c_int, [*:0]const u8) callconv(.c) void = undefined;
pub var lua_rawgeti: *const fn (*State, c_int, c_int) callconv(.c) void = undefined;
pub var lua_objlen: *const fn (*State, c_int) callconv(.c) usize = undefined;
pub var lua_gettop: *const fn (*State) callconv(.c) c_int = undefined;
pub var lua_insert: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var lua_remove: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var lua_pushcclosure: *const fn (*State, CFn, c_int) callconv(.c) void = undefined;
pub var lua_pushlstring: *const fn (*State, [*]const u8, usize) callconv(.c) void = undefined;
pub var lua_setfield: *const fn (*State, c_int, [*:0]const u8) callconv(.c) void = undefined;
pub var lua_createtable: *const fn (*State, c_int, c_int) callconv(.c) void = undefined;
pub var lua_pushnumber: *const fn (*State, f64) callconv(.c) void = undefined;
pub var lua_pushboolean: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var lua_pushnil: *const fn (*State) callconv(.c) void = undefined;
pub var lua_toboolean: *const fn (*State, c_int) callconv(.c) c_int = undefined;
pub var lua_typename: *const fn (*State, c_int) callconv(.c) [*:0]const u8 = undefined;
pub var lua_concat: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var lua_error: *const fn (*State) callconv(.c) noreturn = undefined;
pub var lua_next: *const fn (*State, c_int) callconv(.c) c_int = undefined;
pub var lua_pushvalue: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var luaL_ref: *const fn (*State, c_int) callconv(.c) c_int = undefined;
pub var luaL_where: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var luaL_traceback: *const fn (*State, *State, ?[*:0]const u8, c_int) callconv(.c) void = undefined;
var loaded = false;

pub fn load() !void {
    if (loaded) return;
    const handle = hooks.dlopen(lib_name, @bitCast(std.c.RTLD{ .NOW = true })) orelse return error.LuaJitNotFound;
    inline for (@typeInfo(@This()).@"struct".decl_names) |name| {
        if (comptime !std.mem.startsWith(u8, name, "lua")) continue;
        const ptr = hooks.dlsym(handle, name) orelse return error.MissingFunction;
        @field(@This(), name) = @ptrCast(@alignCast(ptr));
    }
    loaded = true;
}

// calls the function under nargs args to log w/ traceback
pub fn call(l: *State, nargs: c_int, nresults: c_int) bool {
    const base = lua_gettop(l) - nargs;
    lua_pushcclosure(l, &traceback, 0);
    lua_insert(l, base);
    defer lua_remove(l, base);
    if (lua_pcall(l, nargs, nresults, base) != 0) {
        main.log("lua: {s}", .{toString(l, -1)});
        pop(l, 1);
        return false;
    }
    return true;
}

fn traceback(l: *State) callconv(.c) c_int {
    // lua strings are perma null termed
    const msg: ?[*:0]const u8 = @ptrCast(lua_tolstring(l, 1, null));
    luaL_traceback(l, l, msg orelse "error object is not a string", 1);
    return 1;
}

// allows indexing next to the config file
pub fn addSearchPath(l: *State, dir: []const u8) void {
    lua_getfield(l, LUA_GLOBALSINDEX, "package");
    defer pop(l, 1);
    lua_getfield(l, -1, "path");
    var buf: [std.Io.Dir.max_path_bytes * 3]u8 = undefined;
    const path = std.fmt.bufPrint(&buf, "{s}/?.lua;{s}/?/init.lua;{s}", .{ dir, dir, toString(l, -1) }) catch "";
    pop(l, 1);
    if (path.len == 0) return;
    lua_pushlstring(l, path.ptr, path.len);
    lua_setfield(l, -2, "path");
}

pub fn pop(l: *State, n: c_int) void {
    lua_settop(l, -n - 1);
}

pub fn typeName(l: *State, idx: c_int) []const u8 {
    return std.mem.span(lua_typename(l, lua_type(l, idx)));
}

pub fn toString(l: *State, idx: c_int) []const u8 {
    var len: usize = 0;
    const p = lua_tolstring(l, idx, &len) orelse return "";
    return p[0..len];
}
