const input = @import("../input.zig");

pub const functions = .{
    .{ "send", send },
    .{ "is_held", isHeld },
};

fn send(name: []const u8) !void {
    input.send(try bind(name));
}

fn isHeld(name: []const u8) !bool {
    return input.isHeld(try bind(name));
}

fn bind(name: []const u8) !input.Bind {
    return input.bind.fromName(name) orelse error.@"unknown key";
}
