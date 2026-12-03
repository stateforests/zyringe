const std = @import("std");
const input = @import("../input.zig");
const bind = @import("bind.zig");
const config = @import("../config.zig");
const Bind = bind.Bind;

pub const Rebind = struct { from: Bind, to: Bind };

pub const max_override = 64;

var override: ?[]const Rebind = null;
var override_buf: [max_override]Rebind = undefined;

// input rebind mapping
var rebound_keys: [bind.KEY_LAST + 1]?Bind = @splat(null);
var rebound_buttons: [bind.MOUSE_BUTTON_LAST + 1]?Bind = @splat(null);

// where an input goes, picked on press so its repeats and release follow
pub fn route(source: Bind, action: c_int) Bind {
    const slot = slotOf(source) orelse return source;
    if (action == input.PRESS) slot.* = find(source);
    const target = slot.* orelse source;
    if (action == input.RELEASE) slot.* = null;
    return target;
}

// held and rebound away from itself
pub fn isSource(which: Bind) bool {
    const slot = slotOf(which) orelse return false;
    return slot.* != null;
}

pub fn isTarget(which: Bind) bool {
    for (rebound_keys) |t| if (t) |target| if (std.meta.eql(target, which)) return true;
    for (rebound_buttons) |t| if (t) |target| if (std.meta.eql(target, which)) return true;
    return false;
}

// modifiers as the game should see them
pub fn gameMods(mods: c_int) c_int {
    var m = mods;
    for (rebound_keys, 0..) |t, source| if (t) |_| {
        m &= ~bind.modOfKey(@intCast(source));
    };
    for (rebound_keys ++ rebound_buttons) |t| if (t) |target| switch (target) {
        .key => |k| m |= bind.modOfKey(k),
        .button => {},
    };
    return m;
}

// null goes back to the config og
pub fn set(list: ?[]const Rebind) void {
    const l = list orelse {
        override = null;
        return;
    };
    @memcpy(override_buf[0..l.len], l);
    override = override_buf[0..l.len];
}

pub fn reload() void {
    override = null;
}

fn find(source: Bind) ?Bind {
    for (override orelse config.current.rebinds) |r| if (std.meta.eql(r.from, source)) return r.to;
    return null;
}

fn slotOf(which: Bind) ?*?Bind {
    return switch (which) {
        .key => |k| if (k >= 0 and k <= bind.KEY_LAST) &rebound_keys[@intCast(k)] else null,
        .button => |b| if (b >= 0 and b <= bind.MOUSE_BUTTON_LAST) &rebound_buttons[@intCast(b)] else null,
    };
}
