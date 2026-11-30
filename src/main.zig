const std = @import("std");
const builtin = @import("builtin");

const RTLD_NEXT: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
const RTLD_DEEPBIND: c_int = 0x8;
const COLOR_BUFFER_BIT = 0x4000;

const DlsymFn = *const fn (?*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque;
const DlopenFn = *const fn (?[*:0]const u8, c_int) callconv(.c) ?*anyopaque;
const SwapFn = *const fn (?*anyopaque) callconv(.c) void;
const GetProcFn = *const fn ([*:0]const u8) callconv(.c) ?*anyopaque;

extern "c" fn dlvsym(handle: ?*anyopaque, name: [*:0]const u8, version: [*:0]const u8) ?*anyopaque;

var real_dlsym: ?DlsymFn = null;
var real_swap: ?SwapFn = null;
var real_get_proc: ?GetProcFn = null;

var gl_clear_color: ?*const fn (f32, f32, f32, f32) callconv(.c) void = null;
var gl_clear: ?*const fn (c_uint) callconv(.c) void = null;

const hooks = .{
    .{ "glfwSwapBuffers", &real_swap, &swapBuffers },
    .{ "glfwGetProcAddress", &real_get_proc, null },
};

fn log(comptime fmt: []const u8, args: anytype) void {
    var buf: [512]u8 = undefined;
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

fn intercept(comptime table: anytype, name: []const u8, ptr: *anyopaque) ?*anyopaque {
    inline for (table) |h| {
        if (std.mem.eql(u8, name, h[0])) {
            const Slot = @typeInfo(@TypeOf(h[1])).pointer.child;
            @atomicStore(Slot, h[1], @ptrCast(@alignCast(ptr)), .release);
            return if (comptime @TypeOf(h[2]) == @TypeOf(null)) ptr else @ptrCast(@constCast(h[2]));
        }
    }
    return null;
}

// get real dlsym through version cuz it was replaced
fn getRealDlsym() ?DlsymFn {
    if (@atomicLoad(?DlsymFn, &real_dlsym, .acquire)) |f| return f;
    const fallback = if (builtin.cpu.arch == .aarch64) "GLIBC_2.17" else "GLIBC_2.2.5";
    for ([_][*:0]const u8{ "GLIBC_2.34", fallback }) |version| {
        const p = dlvsym(RTLD_NEXT, "dlsym", version) orelse continue;
        const f: DlsymFn = @ptrCast(@alignCast(p));
        @atomicStore(?DlsymFn, &real_dlsym, f, .release);
        return f;
    }
    return null;
}

export fn dlsym(handle: ?*anyopaque, name: [*:0]const u8) callconv(.c) ?*anyopaque {
    const rd = getRealDlsym() orelse return null;
    const ptr = rd(handle, name) orelse return null;
    return intercept(hooks, std.mem.span(name), ptr) orelse ptr;
}

export fn dlopen(path: ?[*:0]const u8, flags: c_int) callconv(.c) ?*anyopaque {
    const rd = getRealDlsym() orelse return null;
    const real: DlopenFn = @ptrCast(@alignCast(rd(RTLD_NEXT, "dlopen") orelse return null));
    // deepbind would allow libraries to skip hooks
    return real(path, flags & ~RTLD_DEEPBIND);
}

fn swapBuffers(win: ?*anyopaque) callconv(.c) void {
    if (gl_clear == null) {
        if (real_get_proc) |gp| {
            gl_clear_color = @ptrCast(@alignCast(gp("glClearColor")));
            gl_clear = @ptrCast(@alignCast(gp("glClear")));
            log("swap hooked", .{});
        }
    }
    if (gl_clear_color) |clear_color| if (gl_clear) |clear| {
        clear_color(1, 0, 0, 1);
        clear(COLOR_BUFFER_BIT);
    };
    if (@atomicLoad(?SwapFn, &real_swap, .acquire)) |swap| swap(win);
}
