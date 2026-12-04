const input = @import("../input.zig");
const modes = @import("../modes.zig");
const config = @import("../config.zig");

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

    fn set(value: f64) !void {
        if (!config.isPositive(value)) return error.@"expected a number above 0";
        input.mouse.setSpeed(value);
    }

    fn get() f64 {
        return input.mouse.speed();
    }

    // back to the mode's or config's speed
    fn reset() void {
        input.mouse.setSpeed(modes.mouseSpeed());
    }
};
