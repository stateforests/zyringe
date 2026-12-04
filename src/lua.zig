const std = @import("std");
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

// loaded at runtime so the build doesn't need luajit and a missing one only disables the config
const library_name = "libluajit-5.1.so.2";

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
pub var lua_rawseti: *const fn (*State, c_int, c_int) callconv(.c) void = undefined;
pub var lua_rawequal: *const fn (*State, c_int, c_int) callconv(.c) c_int = undefined;
pub var lua_objlen: *const fn (*State, c_int) callconv(.c) usize = undefined;
pub var lua_gettop: *const fn (*State) callconv(.c) c_int = undefined;
pub var lua_insert: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var lua_remove: *const fn (*State, c_int) callconv(.c) void = undefined;
pub var lua_pushcclosure: *const fn (*State, CFn, c_int) callconv(.c) void = undefined;
pub var lua_pushlstring: *const fn (*State, [*]const u8, usize) callconv(.c) void = undefined;
pub var lua_setfield: *const fn (*State, c_int, [*:0]const u8) callconv(.c) void = undefined;
pub var lua_settable: *const fn (*State, c_int) callconv(.c) void = undefined;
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
    try hooks.loadLibrary(@This(), library_name, "");
    loaded = true;
}

// basic function call wrapper for error tracebacks
pub fn call(state: *State, argument_count: c_int, result_count: c_int) bool {
    const base = lua_gettop(state) - argument_count;
    lua_pushcclosure(state, &traceback, 0);
    lua_insert(state, base);
    defer lua_remove(state, base);
    if (lua_pcall(state, argument_count, result_count, base) != 0) {
        std.log.scoped(.lua).err("{s}", .{toString(state, -1)});
        pop(state, 1);
        return false;
    }
    return true;
}

fn traceback(state: *State) callconv(.c) c_int {
    // lua strings always end in a nul
    const message: ?[*:0]const u8 = @ptrCast(lua_tolstring(state, 1, null));
    luaL_traceback(state, state, message orelse "error object is not a string", 1);
    return 1;
}

// lets require find files next to the config
pub fn addSearchPath(state: *State, directory: []const u8) void {
    lua_getfield(state, LUA_GLOBALSINDEX, "package");
    defer pop(state, 1);
    lua_getfield(state, -1, "path");
    var buffer: [std.Io.Dir.max_path_bytes * 3]u8 = undefined;
    const path = std.fmt.bufPrint(&buffer, "{s}/?.lua;{s}/?/init.lua;{s}", .{ directory, directory, toString(state, -1) }) catch "";
    pop(state, 1);
    if (path.len == 0) return;
    lua_pushlstring(state, path.ptr, path.len);
    lua_setfield(state, -2, "path");
}

pub fn upvalueIndex(index: c_int) c_int {
    return LUA_GLOBALSINDEX - index;
}

pub fn pop(state: *State, count: c_int) void {
    lua_settop(state, -count - 1);
}

pub fn typeName(state: *State, index: c_int) []const u8 {
    return std.mem.span(lua_typename(state, lua_type(state, index)));
}

pub fn toString(state: *State, index: c_int) []const u8 {
    var length: usize = 0;
    const pointer = lua_tolstring(state, index, &length) orelse return "";
    return pointer[0..length];
}

// wrapper that lets lua call zig functions, checking and converting the arguments and results
pub fn wrap(comptime name: [:0]const u8, comptime function: anytype) CFn {
    return &struct {
        fn wrapped(state: *State) callconv(.c) c_int {
            var arguments: std.meta.ArgsTuple(@TypeOf(function)) = undefined;
            inline for (&arguments, 1..) |*argument, index| {
                argument.* = check(@TypeOf(argument.*), state, index) orelse
                    raise(state, "{s}: argument {d} should be {s}, got {s}", .{ name, index, comptime describe(@TypeOf(argument.*)), typeName(state, index) });
            }
            return push(state, name, @call(.auto, function, arguments));
        }
    }.wrapped;
}

// null when the value at index isn't a T
fn check(comptime T: type, state: *State, index: c_int) ?T {
    const value_type = lua_type(state, index);
    switch (@typeInfo(T)) {
        .optional => |optional| {
            if (value_type == LUA_TNONE or value_type == LUA_TNIL) return @as(T, null);
            return @as(T, check(optional.child, state, index) orelse return null);
        },
        else => {},
    }
    return switch (T) {
        f64 => if (value_type == LUA_TNUMBER) lua_tonumber(state, index) else null,
        c_int => {
            if (value_type != LUA_TNUMBER) return null;
            const value = lua_tonumber(state, index);
            if (value != @trunc(value) or value < std.math.minInt(c_int) or value > std.math.maxInt(c_int)) return null;
            return @intFromFloat(value);
        },
        bool => if (value_type == LUA_TBOOLEAN) lua_toboolean(state, index) != 0 else null,
        // points into lua, only valid until the function returns
        []const u8 => if (value_type == LUA_TSTRING) toString(state, index) else null,
        else => @compileError("unsupported argument type " ++ @typeName(T)),
    };
}

fn describe(comptime T: type) []const u8 {
    return switch (@typeInfo(T)) {
        .optional => |optional| comptime describe(optional.child) ++ " or nil",
        else => switch (T) {
            f64 => "a number",
            c_int => "a whole number",
            bool => "true or false",
            []const u8 => "a string",
            else => @compileError("unsupported argument type " ++ @typeName(T)),
        },
    };
}

// returns how many values were pushed
pub fn push(state: *State, comptime name: []const u8, value: anytype) c_int {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .void => return 0,
        .error_union => {
            const unwrapped = value catch |err| raise(state, "{s}: {s}", .{ name, @errorName(err) });
            return push(state, name, unwrapped);
        },
        .optional => {
            if (value) |inner| return push(state, name, inner);
            lua_pushnil(state);
            return 1;
        },
        .@"struct" => |info| {
            if (!info.is_tuple) @compileError("unsupported result type " ++ @typeName(T));
            inline for (value) |field| _ = push(state, name, field);
            return info.field_names.len;
        },
        // by name
        .@"enum" => {
            const tag = @tagName(value);
            lua_pushlstring(state, tag.ptr, tag.len);
            return 1;
        },
        // the active value, nil for a void one
        .@"union" => switch (value) {
            inline else => |payload| {
                if (@TypeOf(payload) == void) {
                    lua_pushnil(state);
                    return 1;
                }
                return push(state, name, payload);
            },
        },
        else => {},
    }
    switch (T) {
        f64 => lua_pushnumber(state, value),
        c_int => lua_pushnumber(state, @floatFromInt(value)),
        bool => lua_pushboolean(state, @intFromBool(value)),
        []const u8 => lua_pushlstring(state, value.ptr, value.len),
        else => @compileError("unsupported result type " ++ @typeName(T)),
    }
    return 1;
}

// unwinds zig frames without running defers, so don't hold anything when calling
pub fn raise(state: *State, comptime format: []const u8, arguments: anytype) noreturn {
    var buffer: [512]u8 = undefined;
    const message = std.fmt.bufPrint(&buffer, format, arguments) catch format;

    luaL_where(state, 1);
    lua_pushlstring(state, message.ptr, message.len);
    lua_concat(state, 2);
    lua_error(state);
}
