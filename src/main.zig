const std = @import("std");

fn init() callconv(.c) void {
    const msg = "zyringe: hello\n";
    _ = std.c.write(2, msg, msg.len);
}

// runs before glfw exists (they are no contact heh)
export const zyringe_init linksection(".init_array") = &init;
