const std = @import("std");
const render = @import("render.zig");
const window = @import("window.zig");
const hooks = @import("hooks.zig");

const SwapFn = *const fn (?*anyopaque) callconv(.c) void;

pub var real_swap: ?SwapFn = null;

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

fn initRender() void {
    const gp = hooks.real_get_proc orelse {
        render.init_state = .failed;
        return;
    };
    render.init(gp) catch |err| {
        log("render init failed: {s}", .{@errorName(err)});
        render.init_state = .failed;
        return;
    };
    render.init_state = .ready;
    log("render ready", .{});
}

pub fn swapBuffers(win: ?*anyopaque) callconv(.c) void {
    // gl functions only exist after game context fully loads
    if (render.init_state == .pending) initRender();
    const ready = render.init_state == .ready;
    if (ready) {
        const size = window.realFbSize(win);
        render.present(size.w, size.h);
    }
    if (@atomicLoad(?SwapFn, &real_swap, .acquire)) |swap| swap(win);
    // resize between frames
    if (ready) window.applyPending(win);
}
