const input = @import("../input.zig");

pub const functions = .{
    .{ "send", send },
    .{ "is_down", isDown },
};

fn send(name: []const u8) !void {
    input.send(try bind(name));
}

fn isDown(name: []const u8) !bool {
    return input.isDown(try bind(name));
}

fn bind(name: []const u8) !input.Bind {
    return input.bindFromName(name) orelse error.@"unknown key, use names like \"F4\", \"J\", \"LeftAlt\" or \"Mouse4\"";
}
