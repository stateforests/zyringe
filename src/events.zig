const std = @import("std");
const lua = @import("lua.zig");
const config = @import("config.zig");
const modes = @import("modes.zig");
const input = @import("input.zig");
const game = @import("game.zig");

const Event = enum { mode, lock, state };

var started = false;
var last_mode: []const u8 = &.{};
var last_locked = false;
var last_state: game.State = .{};

pub fn listen(state: *lua.State) callconv(.c) c_int {
    if (lua.lua_type(state, 1) != lua.LUA_TSTRING) lua.raise(state, "zyringe.listen: argument 1 should be an event name, got {s}", .{lua.typeName(state, 1)});
    const event = std.meta.stringToEnum(Event, lua.toString(state, 1)) orelse
        lua.raise(state, "zyringe.listen: unknown event \"{s}\"", .{lua.toString(state, 1)});
    if (lua.lua_type(state, 2) != lua.LUA_TFUNCTION) lua.raise(state, "zyringe.listen: argument 2 should be a function, got {s}", .{lua.typeName(state, 2)});

    pushListeners(state, event);
    lua.lua_pushvalue(state, 2);
    lua.lua_rawseti(state, -2, @intCast(lua.lua_objlen(state, -2) + 1));
    lua.lua_pushvalue(state, 2);
    lua.lua_pushcclosure(state, &cancel, 2);
    return 1;
}

// once per frame
pub fn update() void {
    const mode = modes.current().name;
    const locked = input.mouse.isCaptured();
    // the first frame only records what's there
    if (!started) {
        last_mode = std.heap.c_allocator.dupe(u8, mode) catch return;
        last_locked = locked;
        last_state = game.state().state;
        started = true;
        return;
    }
    if (!std.mem.eql(u8, mode, last_mode)) {
        const old_mode = last_mode;
        // the mode name lives in the config, which a reload can free
        last_mode = std.heap.c_allocator.dupe(u8, mode) catch return;
        defer std.heap.c_allocator.free(old_mode);
        fire(.mode, .{ mode, old_mode });
    }
    if (locked != last_locked) {
        last_locked = locked;
        fire(.lock, .{locked});
    }
    // intentionally threaded for maximum report speed
    const snapshot = game.state();
    if (!std.meta.eql(snapshot.state, last_state)) {
        last_state = snapshot.state;
        fire(.state, .{ snapshot.state.screen, snapshot.state.detail, snapshot.changed_at });
    }
}

// upvalue 1 is the listener list, 2 is the function to remove
fn cancel(state: *lua.State) callconv(.c) c_int {
    const list = lua.upvalueIndex(1);
    const count: c_int = @intCast(lua.lua_objlen(state, list));
    var index: c_int = 1;
    while (index <= count) : (index += 1) {
        lua.lua_rawgeti(state, list, index);
        const same = lua.lua_rawequal(state, -1, lua.upvalueIndex(2)) != 0;
        lua.pop(state, 1);
        if (!same) continue;
        var shift = index;
        while (shift < count) : (shift += 1) {
            lua.lua_rawgeti(state, list, shift + 1);
            lua.lua_rawseti(state, list, shift);
        }
        lua.lua_pushnil(state);
        lua.lua_rawseti(state, list, count);
        break;
    }
    return 0;
}

fn fire(event: Event, arguments: anytype) void {
    const state = config.lua_state orelse return;
    pushListeners(state, event);
    const count: c_int = @intCast(lua.lua_objlen(state, -1));
    // copied so listeners can listen or cancel while running
    lua.lua_createtable(state, count, 0);
    var index: c_int = 1;
    while (index <= count) : (index += 1) {
        lua.lua_rawgeti(state, -2, index);
        lua.lua_rawseti(state, -2, index);
    }
    lua.lua_remove(state, -2);
    defer lua.pop(state, 1);
    index = 1;
    while (index <= count) : (index += 1) {
        lua.lua_rawgeti(state, -1, index);
        inline for (arguments) |argument| _ = lua.push(state, "zyringe.listen", argument);
        _ = lua.call(state, arguments.len, 0);
    }
}

fn pushListeners(state: *lua.State, event: Event) void {
    const key = switch (event) {
        inline else => |tag| "zyringe.listen." ++ @tagName(tag),
    };
    lua.lua_getfield(state, lua.LUA_REGISTRYINDEX, key);
    if (lua.lua_type(state, -1) == lua.LUA_TTABLE) return;
    lua.pop(state, 1);
    lua.lua_createtable(state, 0, 0);
    lua.lua_pushvalue(state, -1);
    lua.lua_setfield(state, lua.LUA_REGISTRYINDEX, key);
}
