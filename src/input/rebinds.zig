const std = @import("std");
const input = @import("../input.zig");
const bind_module = @import("bind.zig");
const config = @import("../config.zig");
const lua = @import("../lua.zig");
const Bind = bind_module.Bind;

pub const Rebind = struct { from: Bind, to: Bind };

pub const max_override = 64;

// set from lua until reset or the next config reload
var override: ?[]const Rebind = null;
var override_buffer: [max_override]Rebind = undefined;

// what each held input was rebound to when it was pressed
var held_keys: [bind_module.KEY_LAST + 1]?Bind = @splat(null);
var held_buttons: [bind_module.MOUSE_BUTTON_LAST + 1]?Bind = @splat(null);

// where an input goes, picked on press so its repeats and release follow
pub fn route(source: Bind, action: c_int) Bind {
    const slot = slotOf(source) orelse return source;
    if (action == input.PRESS) slot.* = find(source);
    const target = slot.* orelse source;
    if (action == input.RELEASE) slot.* = null;
    return target;
}

// held and rebound away from itself
pub fn isSource(bind: Bind) bool {
    const slot = slotOf(bind) orelse return false;
    return slot.* != null;
}

pub fn isTarget(bind: Bind) bool {
    for (held_keys) |slot| if (slot) |target| if (std.meta.eql(target, bind)) return true;
    for (held_buttons) |slot| if (slot) |target| if (std.meta.eql(target, bind)) return true;
    return false;
}

// modifiers as the game should see them
pub fn gameModifiers(modifiers: c_int) c_int {
    var result = modifiers;
    for (held_keys, 0..) |slot, source| if (slot) |_| {
        result &= ~bind_module.modifierOfKey(@intCast(source));
    };
    for (held_keys ++ held_buttons) |slot| if (slot) |target| switch (target) {
        .key => |key| result |= bind_module.modifierOfKey(key),
        .button => {},
    };
    return result;
}

// null goes back to the config's
pub fn setOverride(list: ?[]const Rebind) void {
    const rebinds = list orelse {
        override = null;
        return;
    };
    @memcpy(override_buffer[0..rebinds.len], rebinds);
    override = override_buffer[0..rebinds.len];
}

pub fn current() []const Rebind {
    return override orelse config.current.rebinds;
}

// reads the pair lua_next left on the stack and sets bad_name to whatever failed
pub fn read(state: *lua.State, bad_name: *[]const u8) error{ NotAName, UnknownKey }!Rebind {
    return .{ .from = try readSide(state, -2, bad_name), .to = try readSide(state, -1, bad_name) };
}

fn readSide(state: *lua.State, index: c_int, bad_name: *[]const u8) error{ NotAName, UnknownKey }!Bind {
    if (lua.lua_type(state, index) != lua.LUA_TSTRING) {
        bad_name.* = lua.typeName(state, index);
        return error.NotAName;
    }
    const text = lua.toString(state, index);
    return bind_module.fromName(text) orelse {
        bad_name.* = text;
        return error.UnknownKey;
    };
}

fn find(source: Bind) ?Bind {
    for (current()) |rebind| if (std.meta.eql(rebind.from, source)) return rebind.to;
    return null;
}

fn slotOf(bind: Bind) ?*?Bind {
    return switch (bind) {
        .key => |key| if (key >= 0 and key <= bind_module.KEY_LAST) &held_keys[@intCast(key)] else null,
        .button => |button| if (button >= 0 and button <= bind_module.MOUSE_BUTTON_LAST) &held_buttons[@intCast(button)] else null,
    };
}
