const std = @import("std");
const hooks = @import("hooks.zig");

pub const std_options: std.Options = .{ .logFn = writeLog };

// every file logs through a std.log scope, which becomes the area in "zyringe: area: message"
fn writeLog(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime format: []const u8, arguments: anytype) void {
    const area = if (scope == .default) "" else @tagName(scope) ++ ": ";
    const label = switch (level) {
        .err => "error: ",
        .warn => "warning: ",
        .info, .debug => "",
    };
    // big enough for lua tracebacks
    var buffer: [4096]u8 = undefined;
    var writer: std.Io.Writer = .fixed(buffer[0 .. buffer.len - 1]);
    writer.print("zyringe: " ++ area ++ label ++ format, arguments) catch {};
    buffer[writer.end] = '\n';
    _ = std.c.write(2, &buffer, writer.end + 1);
}

// this is monotonic so it's only good for measuring time between calls and nothing else
pub fn milliseconds() f64 {
    var time: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &time);
    return @as(f64, @floatFromInt(time.sec)) * 1000 + @as(f64, @floatFromInt(time.nsec)) / 1_000_000;
}

fn init() callconv(.c) void {
    std.log.info("loaded", .{});
}

// runs as soon as the library is loaded, before the game starts glfw
export const zyringe_init linksection(".init_array") = &init;

// keeps the dlsym and dlopen exports in the build
comptime {
    _ = hooks;
}
