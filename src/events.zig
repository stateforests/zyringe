const std = @import("std");
const lua = @import("lua.zig");
const config = @import("config.zig");
const modes = @import("modes.zig");
const input = @import("input.zig");

const Event = enum { mode, lock };

var primed = false;
var last_mode: []const u8 = &.{};
var last_locked = false;

pub fn listen(l: *lua.State) callconv(.c) c_int {
    if (lua.lua_type(l, 1) != lua.LUA_TSTRING) lua.raise(l, "zyringe.listen: argument 1 should be an event name, got {s}", .{lua.typeName(l, 1)});
    const event = std.meta.stringToEnum(Event, lua.toString(l, 1)) orelse
        lua.raise(l, "zyringe.listen: unknown event \"{s}\"", .{lua.toString(l, 1)});
    if (lua.lua_type(l, 2) != lua.LUA_TFUNCTION) lua.raise(l, "zyringe.listen: argument 2 should be a function, got {s}", .{lua.typeName(l, 2)});

    pushListeners(l, event);
    lua.lua_pushvalue(l, 2);
    lua.lua_rawseti(l, -2, @intCast(lua.lua_objlen(l, -2) + 1));
    lua.lua_pushvalue(l, 2);
    lua.lua_pushcclosure(l, &cancel, 2);
    return 1;
}

// once per frame
pub fn update() void {
    const mode = modes.current().name;
    const locked = input.mouse.isCaptured();
    if (!primed) {
        last_mode = std.heap.c_allocator.dupe(u8, mode) catch return;
        last_locked = locked;
        primed = true;
        return;
    }
    if (!std.mem.eql(u8, mode, last_mode)) {
        const old = last_mode;
        last_mode = std.heap.c_allocator.dupe(u8, mode) catch return;
        defer std.heap.c_allocator.free(old);
        fire(.mode, .{ mode, old });
    }
    if (locked != last_locked) {
        last_locked = locked;
        fire(.lock, .{locked});
    }
}

// upvalues are the listener list & func
fn cancel(l: *lua.State) callconv(.c) c_int {
    const list = lua.upvalueIndex(1);
    const n: c_int = @intCast(lua.lua_objlen(l, list));
    var i: c_int = 1;
    while (i <= n) : (i += 1) {
        lua.lua_rawgeti(l, list, i);
        const same = lua.lua_rawequal(l, -1, lua.upvalueIndex(2)) != 0;
        lua.pop(l, 1);
        if (!same) continue;
        var j = i;
        while (j < n) : (j += 1) {
            lua.lua_rawgeti(l, list, j + 1);
            lua.lua_rawseti(l, list, j);
        }
        lua.lua_pushnil(l);
        lua.lua_rawseti(l, list, n);
        break;
    }
    return 0;
}

fn fire(event: Event, args: anytype) void {
    const l = config.state orelse return;
    pushListeners(l, event);
    const n: c_int = @intCast(lua.lua_objlen(l, -1));
    // copied so listeners can listen or cancel while running
    lua.lua_createtable(l, n, 0);
    var i: c_int = 1;
    while (i <= n) : (i += 1) {
        lua.lua_rawgeti(l, -2, i);
        lua.lua_rawseti(l, -2, i);
    }
    lua.lua_remove(l, -2);
    defer lua.pop(l, 1);
    i = 1;
    while (i <= n) : (i += 1) {
        lua.lua_rawgeti(l, -1, i);
        inline for (args) |arg| push(l, arg);
        _ = lua.call(l, args.len, 0);
    }
}

fn pushListeners(l: *lua.State, event: Event) void {
    const key = switch (event) {
        inline else => |e| "zyringe.listen." ++ @tagName(e),
    };
    lua.lua_getfield(l, lua.LUA_REGISTRYINDEX, key);
    if (lua.lua_type(l, -1) == lua.LUA_TTABLE) return;
    lua.pop(l, 1);
    lua.lua_createtable(l, 0, 0);
    lua.lua_pushvalue(l, -1);
    lua.lua_setfield(l, lua.LUA_REGISTRYINDEX, key);
}

fn push(l: *lua.State, v: anytype) void {
    switch (@TypeOf(v)) {
        bool => lua.lua_pushboolean(l, @intFromBool(v)),
        []const u8 => lua.lua_pushlstring(l, v.ptr, v.len),
        else => @compileError("unsupported event argument " ++ @typeName(@TypeOf(v))),
    }
}
