const std = @import("std");
const input = @import("../input.zig");

pub const groups = .{
    .{ "speed", speed },
};

const speed = struct {
    pub const functions = .{
        .{ "set", set },
        .{ "get", get },
        .{ "reset", reset },
    };

    fn set(n: f64) !void {
        if (!(n > 0) or !std.math.isFinite(n)) return error.@"expected a number above 0";
        input.setMouseSpeed(n);
    }

    fn get() f64 {
        return input.mouseSpeed();
    }

    fn reset() void {
        input.resetMouseSpeed();
    }
};
