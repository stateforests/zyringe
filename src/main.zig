const std = @import("std");
const hooks = @import("hooks.zig");

pub fn log(comptime fmt: []const u8, args: anytype) void {
    // 512 -> 4096. i expect to lower this later but i want to keep it this high for lua tracebacks for now
    var buf: [4096]u8 = undefined;
    var w: std.Io.Writer = .fixed(buf[0 .. buf.len - 1]);
    w.print("zyringe: " ++ fmt, args) catch {};
    buf[w.end] = '\n';
    _ = std.c.write(2, &buf, w.end + 1);
}

fn init() callconv(.c) void {
    log("hello", .{});
}

// runs before glfw exists (they are no contact heh)
export const zyringe_init linksection(".init_array") = &init;

// dlsym and dlopen exports
comptime {
    _ = hooks;
}
