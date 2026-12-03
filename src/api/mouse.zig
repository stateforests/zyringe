const std = @import("std");
const input = @import("../input.zig");
const modes = @import("../modes.zig");

pub const functions = .{
    .{ "locked", locked },
};

pub const groups = .{
    .{ "speed", speed },
};

// false in every screen, inventory and chat included
fn locked() bool {
    return input.mouse.isCaptured();
}

const speed = struct {
    pub const functions = .{
        .{ "set", set },
        .{ "get", get },
        .{ "reset", reset },
    };

    fn set(n: f64) !void {
        if (!(n > 0) or !std.math.isFinite(n)) return error.@"expected a number above 0";
        input.mouse.setSpeed(n);
    }

    fn get() f64 {
        return input.mouse.speed();
    }

    fn reset() void {
        input.mouse.setSpeed(modes.mouseSpeed());
    }
};
