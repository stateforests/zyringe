const bind = @import("bind.zig");
const config = @import("../config.zig");
const input = @import("../input.zig");
const milliseconds = @import("../main.zig").milliseconds;

const Repeat = struct { key: c_int, scancode: c_int, modifiers: c_int };

// after a stall, catch up at most this far instead of sending a burst
const max_behind_ms = 100;

const Held = struct { key: c_int, scancode: c_int, next: f64 };

var held: ?Held = null;
var last_modifiers: c_int = 0;

// replaces the system's repeat while set
pub fn active() bool {
    return config.current.keys.repeat_rate != null;
}

pub fn track(key: c_int, scancode: c_int, action: c_int, modifiers: c_int) void {
    last_modifiers = modifiers;
    if (!active() or bind.modifierOfKey(key) != 0) return;
    if (action == input.PRESS) {
        held = .{ .key = key, .scancode = scancode, .next = milliseconds() + config.current.keys.repeat_delay.? };
    } else if (action == input.RELEASE) {
        if (held) |current| if (current.key == key) {
            held = null;
        };
    }
}

// call until null
pub fn next() ?Repeat {
    const current = &(held orelse return null);
    const rate = config.current.keys.repeat_rate orelse {
        held = null;
        return null;
    };
    // the release can be missed when focus moves
    if (!input.isHeld(.{ .key = current.key })) {
        held = null;
        return null;
    }
    const now = milliseconds();
    if (now < current.next) return null;
    current.next = @max(current.next + 1000 / rate, now - max_behind_ms);
    return .{ .key = current.key, .scancode = current.scancode, .modifiers = last_modifiers };
}
