const modes = @import("../modes.zig");

pub const functions = .{
    .{ "set", modes.set },
    .{ "get", modes.get },
    .{ "reset", modes.reset },
    .{ "toggle", modes.toggle },
};
