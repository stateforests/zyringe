const std = @import("std");
const bind = @import("bind.zig");
const config = @import("../config.zig");
const input = @import("../input.zig");

pub const Repeat = struct { key: c_int, scancode: c_int, mods: c_int };

const max_behind_ms = 100;

const Held = struct { key: c_int, scancode: c_int, next: f64 };

var held: ?Held = null;
var last_mods: c_int = 0;

pub fn active() bool {
    return config.current.keys.repeat_rate != null;
}

pub fn track(key: c_int, scancode: c_int, action: c_int, mods: c_int) void {
    last_mods = mods;
    if (!active() or bind.modOfKey(key) != 0) return;
    if (action == input.PRESS) {
        held = .{ .key = key, .scancode = scancode, .next = now() + config.current.keys.repeat_delay.? };
    } else if (action == input.RELEASE) {
        if (held) |h| if (h.key == key) {
            held = null;
        };
    }
}

// call until null
pub fn next() ?Repeat {
    const h = &(held orelse return null);
    const rate = config.current.keys.repeat_rate orelse {
        held = null;
        return null;
    };
    // release can be missed when focus moves
    if (!input.isHeld(.{ .key = h.key })) {
        held = null;
        return null;
    }
    const t = now();
    if (t < h.next) return null;
    h.next = @max(h.next + 1000 / rate, t - max_behind_ms);
    return .{ .key = h.key, .scancode = h.scancode, .mods = last_mods };
}

fn now() f64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(f64, @floatFromInt(ts.sec)) * 1000 + @as(f64, @floatFromInt(ts.nsec)) / 1_000_000;
}
