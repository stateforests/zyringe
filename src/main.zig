const std = @import("std");
const builtin = @import("builtin");
const gl = @import("gl.zig");
const render = @import("render.zig");

const RTLD_NEXT: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
const RTLD_DEEPBIND: c_int = 0x8;
const PRESS = 1;
const KEY_F1 = 290;

const DlsymFn = *const fn (?*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque;
const DlopenFn = *const fn (?[*:0]const u8, c_int) callconv(.c) ?*anyopaque;
const SwapFn = *const fn (?*anyopaque) callconv(.c) void;
const SizeFn = *const fn (?*anyopaque, ?*c_int, ?*c_int) callconv(.c) void;
const KeyCb = *const fn (?*anyopaque, c_int, c_int, c_int, c_int) callconv(.c) void;
const SetKeyCbFn = *const fn (?*anyopaque, ?KeyCb) callconv(.c) ?KeyCb;

extern "c" fn dlvsym(handle: ?*anyopaque, name: [*:0]const u8, version: [*:0]const u8) ?*anyopaque;

var real_dlsym: ?DlsymFn = null;
var real_swap: ?SwapFn = null;
var real_get_proc: ?gl.GetProcFn = null;
var real_get_fb_size: ?SizeFn = null;
var real_set_key_cb: ?SetKeyCbFn = null;

var game_key_cb: ?KeyCb = null;

var show_quad = true;

const hooks = .{
    .{ "glfwSwapBuffers", &real_swap, &swapBuffers },
    .{ "glfwGetProcAddress", &real_get_proc, null },
    .{ "glfwGetFramebufferSize", &real_get_fb_size, null },
    .{ "glfwSetKeyCallback", &real_set_key_cb, &setKeyCallback },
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
    if (render.init_state == .ready and show_quad) {
        var w: c_int = 0;
        var h: c_int = 0;
        if (real_get_fb_size) |f| f(win, &w, &h);
        render.drawQuad(w, h);
    }
    if (@atomicLoad(?SwapFn, &real_swap, .acquire)) |swap| swap(win);
}

fn setKeyCallback(win: ?*anyopaque, cb: ?KeyCb) callconv(.c) ?KeyCb {
    const prev = game_key_cb;
    game_key_cb = cb;
    if (real_set_key_cb) |f| _ = f(win, if (cb != null) &keyCallback else null);
    return prev;
}

fn keyCallback(win: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, mods: c_int) callconv(.c) void {
    if (key == KEY_F1) {
        if (action == PRESS) show_quad = !show_quad;
        return;
    }
    if (game_key_cb) |cb| cb(win, key, scancode, action, mods);
}
