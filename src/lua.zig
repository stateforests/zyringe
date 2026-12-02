const std = @import("std");
const main = @import("main.zig");

pub const LUA_TNIL = 0;
pub const LUA_TNUMBER = 3;
pub const LUA_TSTRING = 4;
pub const LUA_TTABLE = 5;

// HACK: loaded at runtime so luajit isn't needed during build, and it's non-fatal if it's missing
const lib_name = "libluajit-5.1.so.2";

pub const State = opaque {};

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
var loaded = false;

pub fn load() !void {
    if (loaded) return;
    const handle = main.dlopen(lib_name, @bitCast(std.c.RTLD{ .NOW = true })) orelse return error.LuaJitNotFound;
    inline for (@typeInfo(@This()).@"struct".decl_names) |name| {
        if (comptime !std.mem.startsWith(u8, name, "lua")) continue;
        const ptr = main.dlsym(handle, name) orelse return error.MissingFunction;
        @field(@This(), name) = @ptrCast(@alignCast(ptr));
    }
    loaded = true;
}

pub fn pop(l: *State, n: c_int) void {
    lua_settop(l, -n - 1);
}

pub fn toString(l: *State, idx: c_int) []const u8 {
    var len: usize = 0;
    const p = lua_tolstring(l, idx, &len) orelse return "";
    return p[0..len];
}
