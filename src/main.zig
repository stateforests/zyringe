const std = @import("std");
const builtin = @import("builtin");
const render = @import("render.zig");
const window = @import("window.zig");
const GetProcFn = @import("gl.zig").GetProcFn;

const RTLD_NEXT: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
const RTLD_DEEPBIND: c_int = 0x8;
const PRESS = 1;
const KEY_F1 = 290;
const KEY_F2 = 291;
const KEY_F4 = 293;

const DlsymFn = *const fn (?*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque;
const DlopenFn = *const fn (?[*:0]const u8, c_int) callconv(.c) ?*anyopaque;
const SwapFn = *const fn (?*anyopaque) callconv(.c) void;
const KeyCb = *const fn (?*anyopaque, c_int, c_int, c_int, c_int) callconv(.c) void;
const SetKeyCbFn = *const fn (?*anyopaque, ?KeyCb) callconv(.c) ?KeyCb;
const ResBind = struct { key: c_int, w: c_int, h: c_int };

extern "c" fn dlvsym(handle: ?*anyopaque, name: [*:0]const u8, version: [*:0]const u8) ?*anyopaque;

var real_dlsym: ?DlsymFn = null;
var real_swap: ?SwapFn = null;
var real_get_proc: ?GetProcFn = null;
var real_glx_gpa: ?GetProcFn = null;
var real_glx_gpa_arb: ?GetProcFn = null;
var real_egl_gpa: ?GetProcFn = null;
var real_set_key_cb: ?SetKeyCbFn = null;

var game_key_cb: ?KeyCb = null;

const glfw_hooks = .{
    .{ "glfwSwapBuffers", &real_swap, &swapBuffers },
    .{ "glfwGetProcAddress", &real_get_proc, gpaHook(&real_get_proc) },
    .{ "glXGetProcAddress", &real_glx_gpa, gpaHook(&real_glx_gpa) },
    .{ "glXGetProcAddressARB", &real_glx_gpa_arb, gpaHook(&real_glx_gpa_arb) },
    .{ "eglGetProcAddress", &real_egl_gpa, gpaHook(&real_egl_gpa) },
    .{ "glfwSetKeyCallback", &real_set_key_cb, &setKeyCallback },
    .{ "glfwGetFramebufferSize", &window.real_get_fb_size, &window.getFramebufferSize },
    .{ "glfwGetWindowSize", &window.real_get_win_size, &window.getWindowSize },
    .{ "glfwSetFramebufferSizeCallback", &window.real_set_fb_cb, &window.setFramebufferSizeCallback },
    .{ "glfwSetWindowSizeCallback", &window.real_set_win_cb, &window.setWindowSizeCallback },
};

const gl_hooks = .{
    .{ "glBindFramebuffer", &render.real_bind_fb, &render.bindFramebufferHook },
    .{ "glBindFramebufferEXT", &render.real_bind_fb_ext, &render.bindFramebufferExtHook },
};

const res_binds = [_]ResBind{
    .{ .key = KEY_F1, .w = 340, .h = 1080 },
    .{ .key = KEY_F2, .w = 1920, .h = 300 },
    .{ .key = KEY_F4, .w = 384, .h = 16384 },
};

pub fn log(comptime fmt: []const u8, args: anytype) void {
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

fn intercept(comptime hooks: anytype, name: []const u8, ptr: *anyopaque) ?*anyopaque {
    inline for (hooks) |h| {
        if (std.mem.eql(u8, name, h[0])) {
            const Slot = @typeInfo(@TypeOf(h[1])).pointer.child;
            @atomicStore(Slot, h[1], @ptrCast(@alignCast(ptr)), .release);
            return @ptrCast(@constCast(h[2]));
        }
    }
    return null;
}

fn gpaHook(comptime real: *?GetProcFn) GetProcFn {
    return &struct {
        fn hook(name: [*:0]const u8) callconv(.c) ?*anyopaque {
            const f = @atomicLoad(?GetProcFn, real, .acquire) orelse return null;
            const ptr = f(name) orelse return null;
            return intercept(gl_hooks, std.mem.span(name), ptr) orelse ptr;
        }
    }.hook;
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
    const n = std.mem.span(name);
    return intercept(glfw_hooks, n, ptr) orelse intercept(gl_hooks, n, ptr) orelse ptr;
}

export fn dlopen(path: ?[*:0]const u8, flags: c_int) callconv(.c) ?*anyopaque {
    const rd = getRealDlsym() orelse return null;
    const real: DlopenFn = @ptrCast(@alignCast(rd(RTLD_NEXT, "dlopen") orelse return null));
    // deepbind would allow libraries to skip hooks
    return real(path, flags & ~RTLD_DEEPBIND);
}

fn initRender() void {
    const gp = real_get_proc orelse {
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

fn swapBuffers(win: ?*anyopaque) callconv(.c) void {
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

fn setKeyCallback(win: ?*anyopaque, cb: ?KeyCb) callconv(.c) ?KeyCb {
    const prev = game_key_cb;
    game_key_cb = cb;
    if (real_set_key_cb) |f| _ = f(win, if (cb != null) &keyCallback else null);
    return prev;
}

fn keyCallback(win: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, mods: c_int) callconv(.c) void {
    for (res_binds) |b| {
        if (b.key != key) continue;
        if (action == PRESS) window.toggleResolution(b.w, b.h);
        return;
    }
    if (game_key_cb) |cb| cb(win, key, scancode, action, mods);
}
