const std = @import("std");
const builtin = @import("builtin");
const render = @import("render.zig");
const window = render.window;
const input = @import("input.zig");
const clipboard = @import("clipboard.zig");
const GetProcFn = render.gl.GetProcFn;

const RTLD_NEXT: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
const RTLD_DEEPBIND: c_int = 0x8;

const DlsymFn = *const fn (?*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque;
const DlopenFn = *const fn (?[*:0]const u8, c_int) callconv(.c) ?*anyopaque;

extern "c" fn dlvsym(handle: ?*anyopaque, name: [*:0]const u8, version: [*:0]const u8) ?*anyopaque;

var real_dlsym: ?DlsymFn = null;
pub var real_get_proc: ?GetProcFn = null;
var real_glx_gpa: ?GetProcFn = null;
var real_glx_gpa_arb: ?GetProcFn = null;
var real_egl_gpa: ?GetProcFn = null;

const glfw_hooks = .{
    .{ "glfwSwapBuffers", &render.real_swap, &render.swapBuffers },
    .{ "glfwGetProcAddress", &real_get_proc, gpaHook(&real_get_proc) },
    .{ "glXGetProcAddress", &real_glx_gpa, gpaHook(&real_glx_gpa) },
    .{ "glXGetProcAddressARB", &real_glx_gpa_arb, gpaHook(&real_glx_gpa_arb) },
    .{ "eglGetProcAddress", &real_egl_gpa, gpaHook(&real_egl_gpa) },
    .{ "glfwSetKeyCallback", &input.real_set_key_cb, &input.setKeyCallback },
    .{ "glfwSetMouseButtonCallback", &input.real_set_button_cb, &input.setMouseButtonCallback },
    .{ "glfwSetCharCallback", &input.real_set_char_cb, &input.setCharCallback },
    .{ "glfwSetCharModsCallback", &input.real_set_char_mods_cb, &input.setCharModsCallback },
    .{ "glfwGetKey", &input.real_get_key, &input.getKey },
    .{ "glfwGetKeyScancode", &input.keymap.real_get_key_scancode, &input.keymap.getKeyScancode },
    .{ "glfwGetMouseButton", &input.real_get_button, &input.getMouseButton },
    .{ "glfwSetCursorPosCallback", &input.real_set_cursor_cb, &input.setCursorPosCallback },
    .{ "glfwGetCursorPos", &input.real_get_cursor_pos, &input.getCursorPos },
    .{ "glfwSetCursorPos", &input.real_set_cursor_pos, &input.setCursorPos },
    .{ "glfwSetInputMode", &input.real_set_input_mode, &input.setInputMode },
    .{ "glfwGetFramebufferSize", &window.real_get_fb_size, &window.getFramebufferSize },
    .{ "glfwGetWindowSize", &window.real_get_win_size, &window.getWindowSize },
    .{ "glfwSetFramebufferSizeCallback", &window.real_set_fb_cb, &window.setFramebufferSizeCallback },
    .{ "glfwSetWindowSizeCallback", &window.real_set_win_cb, &window.setWindowSizeCallback },
    .{ "glfwSetClipboardString", &clipboard.real_set_clipboard, &clipboard.setClipboardString },
};
const gl_hooks = .{
    .{ "glBindFramebuffer", &render.resolution.real_bind_fb, &render.resolution.bindFramebufferHook },
    .{ "glBindFramebufferEXT", &render.resolution.real_bind_fb_ext, &render.resolution.bindFramebufferExtHook },
};

pub export fn dlsym(handle: ?*anyopaque, name: [*:0]const u8) callconv(.c) ?*anyopaque {
    const rd = getRealDlsym() orelse return null;
    const ptr = rd(handle, name) orelse return null;
    const n = std.mem.span(name);
    return intercept(glfw_hooks, n, ptr) orelse intercept(gl_hooks, n, ptr) orelse ptr;
}

pub export fn dlopen(path: ?[*:0]const u8, flags: c_int) callconv(.c) ?*anyopaque {
    const rd = getRealDlsym() orelse return null;
    const real: DlopenFn = @ptrCast(@alignCast(rd(RTLD_NEXT, "dlopen") orelse return null));
    // deepbind would allow libraries to skip hooks
    return real(path, flags & ~RTLD_DEEPBIND);
}

// fills T's function pointers with prefix ++ their name, @typeInfo only sees pub ones
pub fn loadLibrary(comptime T: type, name: [*:0]const u8, comptime prefix: [:0]const u8) !void {
    const handle = dlopen(name, @bitCast(std.c.RTLD{ .NOW = true })) orelse return error.LibraryNotFound;
    inline for (@typeInfo(T).@"struct".decl_names) |decl| {
        if (comptime isFnPtr(@TypeOf(@field(T, decl)))) {
            const p = dlsym(handle, prefix ++ decl) orelse return error.MissingFunction;
            @field(T, decl) = @ptrCast(@alignCast(p));
        }
    }
}

pub fn isFnPtr(comptime T: type) bool {
    const info = @typeInfo(T);
    return info == .pointer and @typeInfo(info.pointer.child) == .@"fn";
}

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
