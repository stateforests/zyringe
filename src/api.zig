const std = @import("std");
const lua = @import("lua.zig");

// `zyringe.<group>.<name>`
// api/<group>.zig defines <name>(...)
// lua functions in `functions` and nested groups in `groups`
const zyringe = struct {
    pub const groups = .{
        .{ "resolution", @import("api/resolution.zig") },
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
        lua.lua_pushcclosure(l, wrap(path ++ "." ++ func[0], func[1]), 0);
        lua.lua_setfield(l, -2, func[0]);
    }
    inline for (groups) |group| {
        pushGroup(l, path ++ "." ++ group[0], group[1]);
        lua.lua_setfield(l, -2, group[0]);
    }
}

fn wrap(comptime name: [:0]const u8, comptime f: anytype) lua.CFn {
    return &struct {
        fn call(l: *lua.State) callconv(.c) c_int {
            var args: std.meta.ArgsTuple(@TypeOf(f)) = undefined;
            inline for (&args, 1..) |*arg, i| {
                arg.* = check(@TypeOf(arg.*), l, i) orelse
                    raise(l, "{s}: argument {d} should be {s}, got {s}", .{ name, i, comptime describe(@TypeOf(arg.*)), lua.typeName(l, i) });
            }
            return push(l, name, @call(.auto, f, args));
        }
    }.call;
}

// null when i =/ type(T)
fn check(comptime T: type, l: *lua.State, i: c_int) ?T {
    const t = lua.lua_type(l, i);
    switch (@typeInfo(T)) {
        .optional => |o| {
            if (t == lua.LUA_TNONE or t == lua.LUA_TNIL) return @as(T, null);
            return @as(T, check(o.child, l, i) orelse return null);
        },
        else => {},
    }
    return switch (T) {
        f64 => if (t == lua.LUA_TNUMBER) lua.lua_tonumber(l, i) else null,
        c_int => {
            if (t != lua.LUA_TNUMBER) return null;
            const v = lua.lua_tonumber(l, i);
            if (v != @trunc(v) or v < std.math.minInt(c_int) or v > std.math.maxInt(c_int)) return null;
            return @intFromFloat(v);
        },
        bool => if (t == lua.LUA_TBOOLEAN) lua.lua_toboolean(l, i) != 0 else null,
        // only valid during call
        []const u8 => if (t == lua.LUA_TSTRING) lua.toString(l, i) else null,
        else => @compileError("unsupported argument type " ++ @typeName(T)),
    };
}

fn describe(comptime T: type) []const u8 {
    return switch (@typeInfo(T)) {
        .optional => |o| comptime describe(o.child) ++ " or nil",
        else => switch (T) {
            f64 => "a number",
            c_int => "a whole number",
            bool => "true or false",
            []const u8 => "a string",
            else => @compileError("unsupported argument type " ++ @typeName(T)),
        },
    };
}

// for checking how many results were pushed
fn push(l: *lua.State, comptime name: []const u8, v: anytype) c_int {
    const T = @TypeOf(v);
    switch (@typeInfo(T)) {
        .void => return 0,
        .error_union => {
            const ok = v catch |err| raise(l, "{s}: {s}", .{ name, @errorName(err) });
            return push(l, name, ok);
        },
        .optional => {
            if (v) |inner| return push(l, name, inner);
            lua.lua_pushnil(l);
            return 1;
        },
        .@"struct" => |s| {
            if (!s.is_tuple) @compileError("unsupported result type " ++ @typeName(T));
            inline for (v) |field| _ = push(l, name, field);
            return s.field_names.len;
        },
        else => {},
    }
    switch (T) {
        f64 => lua.lua_pushnumber(l, v),
        c_int => lua.lua_pushnumber(l, @floatFromInt(v)),
        bool => lua.lua_pushboolean(l, @intFromBool(v)),
        []const u8 => lua.lua_pushlstring(l, v.ptr, v.len),
        else => @compileError("unsupported result type " ++ @typeName(T)),
    }
    return 1;
}

// unwinds zig frames w/o running defers, so don't hold anything when calling
fn raise(l: *lua.State, comptime fmt: []const u8, args: anytype) noreturn {
    var buf: [512]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, fmt, args) catch fmt;

    lua.luaL_where(l, 1);
    lua.lua_pushlstring(l, msg.ptr, msg.len);
    lua.lua_concat(l, 2);
    lua.lua_error(l);
}
