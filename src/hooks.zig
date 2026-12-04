const std = @import("std");
const builtin = @import("builtin");
const render = @import("render.zig");
const resolution = render.resolution;
const input = @import("input.zig");
const clipboard = @import("clipboard.zig");
const GetProcFn = render.gl.GetProcFn;

const RTLD_NEXT: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
const RTLD_DEEPBIND: c_int = 0x8;

const DlsymFn = *const fn (?*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque;
const DlopenFn = *const fn (?[*:0]const u8, c_int) callconv(.c) ?*anyopaque;

extern "c" fn dlvsym(handle: ?*anyopaque, name: [*:0]const u8, version: [*:0]const u8) ?*anyopaque;

pub var real_get_proc_address: ?GetProcFn = null;

var real_dlsym: ?DlsymFn = null;
var real_glx_get_proc_address: ?GetProcFn = null;
var real_glx_get_proc_address_arb: ?GetProcFn = null;
var real_egl_get_proc_address: ?GetProcFn = null;

// anything the game looks up through dlsym
const dlsym_hooks = .{
    .{ "glfwSwapBuffers", &render.real_swap_buffers, &render.swapBuffers },
    .{ "glfwGetProcAddress", &real_get_proc_address, wrapGetProcAddress(&real_get_proc_address) },
    .{ "glXGetProcAddress", &real_glx_get_proc_address, wrapGetProcAddress(&real_glx_get_proc_address) },
    .{ "glXGetProcAddressARB", &real_glx_get_proc_address_arb, wrapGetProcAddress(&real_glx_get_proc_address_arb) },
    .{ "eglGetProcAddress", &real_egl_get_proc_address, wrapGetProcAddress(&real_egl_get_proc_address) },
    .{ "glfwSetKeyCallback", &input.real_set_key_callback, &input.setKeyCallback },
    .{ "glfwSetMouseButtonCallback", &input.real_set_mouse_button_callback, &input.setMouseButtonCallback },
    .{ "glfwSetCharCallback", &input.real_set_char_callback, &input.setCharCallback },
    .{ "glfwSetCharModsCallback", &input.real_set_char_mods_callback, &input.setCharModsCallback },
    .{ "glfwGetKey", &input.real_get_key, &input.getKey },
    .{ "glfwGetKeyScancode", &input.real_get_key_scancode, &input.getKeyScancode },
    .{ "glfwGetMouseButton", &input.real_get_mouse_button, &input.getMouseButton },
    .{ "glfwSetCursorPosCallback", &input.real_set_cursor_pos_callback, &input.setCursorPosCallback },
    .{ "glfwGetCursorPos", &input.real_get_cursor_pos, &input.getCursorPos },
    .{ "glfwSetCursorPos", &input.real_set_cursor_pos, &input.setCursorPos },
    .{ "glfwSetInputMode", &input.real_set_input_mode, &input.setInputMode },
    .{ "glfwGetFramebufferSize", &resolution.real_get_framebuffer_size, &resolution.getFramebufferSize },
    .{ "glfwGetWindowSize", &resolution.real_get_window_size, &resolution.getWindowSize },
    .{ "glfwSetFramebufferSizeCallback", &resolution.real_set_framebuffer_size_callback, &resolution.setFramebufferSizeCallback },
    .{ "glfwSetWindowSizeCallback", &resolution.real_set_window_size_callback, &resolution.setWindowSizeCallback },
    .{ "glfwSetClipboardString", &clipboard.real_set_clipboard_string, &clipboard.setClipboardString },
};

// gl functions also come through the get proc address functions
const gl_hooks = .{
    .{ "glBindFramebuffer", &resolution.real_bind_framebuffer, &resolution.bindFramebuffer },
    .{ "glBindFramebufferEXT", &resolution.real_bind_framebuffer_ext, &resolution.bindFramebufferEXT },
};

pub export fn dlsym(handle: ?*anyopaque, name: [*:0]const u8) callconv(.c) ?*anyopaque {
    const real = realDlsym() orelse return null;
    const symbol = real(handle, name) orelse return null;
    const name_slice = std.mem.span(name);
    return intercept(dlsym_hooks, name_slice, symbol) orelse intercept(gl_hooks, name_slice, symbol) orelse symbol;
}

pub export fn dlopen(path: ?[*:0]const u8, flags: c_int) callconv(.c) ?*anyopaque {
    const real_dlsym_function = realDlsym() orelse return null;
    const real: DlopenFn = @ptrCast(@alignCast(real_dlsym_function(RTLD_NEXT, "dlopen") orelse return null));
    // deepbind would let libraries skip zyringe's hooks
    return real(path, flags & ~RTLD_DEEPBIND);
}

// fills T's function pointers with prefix ++ their name, they have to be pub for @typeInfo to see them
pub fn loadLibrary(comptime T: type, name: [*:0]const u8, comptime prefix: [:0]const u8) !void {
    const handle = dlopen(name, @bitCast(std.c.RTLD{ .NOW = true })) orelse return error.LibraryNotFound;
    inline for (@typeInfo(T).@"struct".decl_names) |declaration| {
        if (comptime isFunctionPointer(@TypeOf(@field(T, declaration)))) {
            const symbol = dlsym(handle, prefix ++ declaration) orelse return error.MissingFunction;
            @field(T, declaration) = @ptrCast(@alignCast(symbol));
        }
    }
}

pub fn isFunctionPointer(comptime T: type) bool {
    const info = @typeInfo(T);
    return info == .pointer and @typeInfo(info.pointer.child) == .@"fn";
}

fn intercept(comptime hooks: anytype, name: []const u8, symbol: *anyopaque) ?*anyopaque {
    inline for (hooks) |hook| {
        if (std.mem.eql(u8, name, hook[0])) {
            const Slot = @typeInfo(@TypeOf(hook[1])).pointer.child;
            @atomicStore(Slot, hook[1], @ptrCast(@alignCast(symbol)), .release);
            return @ptrCast(@constCast(hook[2]));
        }
    }
    return null;
}

fn wrapGetProcAddress(comptime real: *?GetProcFn) GetProcFn {
    return &struct {
        fn getProcAddress(name: [*:0]const u8) callconv(.c) ?*anyopaque {
            const function = @atomicLoad(?GetProcFn, real, .acquire) orelse return null;
            const symbol = function(name) orelse return null;
            return intercept(gl_hooks, std.mem.span(name), symbol) orelse symbol;
        }
    }.getProcAddress;
}

// zyringe's dlsym export hides the real one, so query by version
fn realDlsym() ?DlsymFn {
    if (@atomicLoad(?DlsymFn, &real_dlsym, .acquire)) |function| return function;
    const fallback = if (builtin.cpu.arch == .aarch64) "GLIBC_2.17" else "GLIBC_2.2.5";
    for ([_][*:0]const u8{ "GLIBC_2.34", fallback }) |version| {
        const symbol = dlvsym(RTLD_NEXT, "dlsym", version) orelse continue;
        const function: DlsymFn = @ptrCast(@alignCast(symbol));
        @atomicStore(?DlsymFn, &real_dlsym, function, .release);
        return function;
    }
    return null;
}
