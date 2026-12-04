const std = @import("std");
const gl = @import("gl.zig");
const GlState = @import("../render.zig").GlState;
const log = std.log.scoped(.resolution);

pub const Size = struct { width: c_int = 0, height: c_int = 0 };

const GetSizeFn = *const fn (?*anyopaque, ?*c_int, ?*c_int) callconv(.c) void;
const SizeCallback = *const fn (?*anyopaque, c_int, c_int) callconv(.c) void;
const SetSizeCallbackFn = *const fn (?*anyopaque, ?SizeCallback) callconv(.c) ?SizeCallback;
const BindFramebufferFn = *const fn (gl.Enum, gl.Uint) callconv(.c) void;

pub var real_get_framebuffer_size: ?GetSizeFn = null;
pub var real_get_window_size: ?GetSizeFn = null;
pub var real_set_framebuffer_size_callback: ?SetSizeCallbackFn = null;
pub var real_set_window_size_callback: ?SetSizeCallbackFn = null;
pub var real_bind_framebuffer: ?BindFramebufferFn = null;
pub var real_bind_framebuffer_ext: ?BindFramebufferFn = null;

var game_framebuffer_size_callback: ?SizeCallback = null;
var game_window_size_callback: ?SizeCallback = null;

// null when the game gets the real window size
var forced: ?Size = null;
// changes wait for the end of the frame
var change_pending = false;
var pending: ?Size = null;
// what the game draws into instead of the window while a resolution is forced
var active_target: ?Target = null;

const Target = struct {
    framebuffer: gl.Uint = 0,
    texture: gl.Texture = .{},
    depth_stencil: gl.Uint = 0,

    fn init(size: Size) !Target {
        const max = @min(gl.getInt(gl.MAX_TEXTURE_SIZE), gl.getInt(gl.MAX_RENDERBUFFER_SIZE));
        if (size.width <= 0 or size.height <= 0 or size.width > max or size.height > max) return error.UnsupportedSize;

        const saved = GlState.save();
        defer saved.restore();

        var target: Target = .{ .texture = .{ .width = size.width, .height = size.height } };
        errdefer target.deinit();

        target.texture.id = gl.create(gl.genTextures);
        gl.bindTexture(gl.TEXTURE_2D, target.texture.id);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, size.width, size.height, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);

        target.depth_stencil = gl.create(gl.genRenderbuffers);
        gl.bindRenderbuffer(gl.RENDERBUFFER, target.depth_stencil);
        gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH24_STENCIL8, size.width, size.height);

        target.framebuffer = gl.create(gl.genFramebuffers);
        gl.bindFramebuffer(gl.FRAMEBUFFER, target.framebuffer);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, target.texture.id, 0);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.RENDERBUFFER, target.depth_stencil);
        if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) != gl.FRAMEBUFFER_COMPLETE) return error.IncompleteFramebuffer;

        return target;
    }

    fn deinit(target: *Target) void {
        gl.destroy(gl.deleteFramebuffers, &target.framebuffer);
        gl.destroy(gl.deleteTextures, &target.texture.id);
        gl.destroy(gl.deleteRenderbuffers, &target.depth_stencil);
    }
};

pub fn getFramebufferSize(glfw_window: ?*anyopaque, width: ?*c_int, height: ?*c_int) callconv(.c) void {
    writeSize(gameFramebufferSize(glfw_window), width, height);
}

pub fn getWindowSize(glfw_window: ?*anyopaque, width: ?*c_int, height: ?*c_int) callconv(.c) void {
    writeSize(gameWindowSize(glfw_window), width, height);
}

pub fn setFramebufferSizeCallback(glfw_window: ?*anyopaque, callback: ?SizeCallback) callconv(.c) ?SizeCallback {
    const previous = game_framebuffer_size_callback;
    game_framebuffer_size_callback = callback;
    if (real_set_framebuffer_size_callback) |real| _ = real(glfw_window, &framebufferSizeCallback);
    return previous;
}

pub fn setWindowSizeCallback(glfw_window: ?*anyopaque, callback: ?SizeCallback) callconv(.c) ?SizeCallback {
    const previous = game_window_size_callback;
    game_window_size_callback = callback;
    if (real_set_window_size_callback) |real| _ = real(glfw_window, &windowSizeCallback);
    return previous;
}

pub fn bindFramebuffer(binding: gl.Enum, framebuffer: gl.Uint) callconv(.c) void {
    if (real_bind_framebuffer) |real| real(binding, redirect(framebuffer));
}

pub fn bindFramebufferEXT(binding: gl.Enum, framebuffer: gl.Uint) callconv(.c) void {
    if (real_bind_framebuffer_ext) |real| real(binding, redirect(framebuffer));
}

pub fn realFramebufferSize(glfw_window: ?*anyopaque) Size {
    return querySize(real_get_framebuffer_size, glfw_window);
}

// null goes back to the window size
pub fn force(size: ?Size) void {
    change_pending = true;
    pending = size;
}

// includes a change that hasn't happened yet
pub fn targetSize() ?Size {
    return if (change_pending) pending else forced;
}

// null when not forced
pub fn currentTarget() ?Target {
    return active_target;
}

pub fn applyPending(glfw_window: ?*anyopaque) void {
    if (!change_pending) return;
    change_pending = false;
    replaceTarget(pending) catch |err| {
        const size = pending.?;
        log.err("can't use {d}x{d}, {s}", .{ size.width, size.height, @errorName(err) });
        return;
    };
    forced = pending;
    if (forced) |size| log.info("{d}x{d}", .{ size.width, size.height }) else log.info("window size", .{});

    const window_size = gameWindowSize(glfw_window);
    const framebuffer_size = gameFramebufferSize(glfw_window);
    if (game_window_size_callback) |callback| callback(glfw_window, window_size.width, window_size.height);
    if (game_framebuffer_size_callback) |callback| callback(glfw_window, framebuffer_size.width, framebuffer_size.height);
}

// the forced resolution is centered, so the cursor has to shift with it
pub fn cursorOffset(glfw_window: ?*anyopaque) [2]f64 {
    if (forced == null) return .{ 0, 0 };
    const real = realWindowSize(glfw_window);
    const game = gameWindowSize(glfw_window);
    return .{
        @floatFromInt(@divTrunc(real.width - game.width, 2)),
        @floatFromInt(@divTrunc(real.height - game.height, 2)),
    };
}

// null goes back to drawing straight to the window
fn replaceTarget(size: ?Size) !void {
    const next: ?Target = if (size) |wanted| try Target.init(wanted) else null;
    const old_framebuffer = redirect(0);
    const new_framebuffer = if (next) |created| created.framebuffer else 0;
    // the game may already have the old one bound
    if (gl.getUint(gl.DRAW_FRAMEBUFFER_BINDING) == old_framebuffer) gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, new_framebuffer);
    if (gl.getUint(gl.READ_FRAMEBUFFER_BINDING) == old_framebuffer) gl.bindFramebuffer(gl.READ_FRAMEBUFFER, new_framebuffer);
    if (active_target) |*old| old.deinit();
    active_target = next;
}

// the game draws to framebuffer 0, which means the window
fn redirect(framebuffer: gl.Uint) gl.Uint {
    if (framebuffer != 0) return framebuffer;
    return if (active_target) |current| current.framebuffer else 0;
}

fn realWindowSize(glfw_window: ?*anyopaque) Size {
    return querySize(real_get_window_size, glfw_window);
}

fn gameFramebufferSize(glfw_window: ?*anyopaque) Size {
    return forced orelse realFramebufferSize(glfw_window);
}

fn gameWindowSize(glfw_window: ?*anyopaque) Size {
    return if (forced) |size| forcedWindowSize(glfw_window, size) else realWindowSize(glfw_window);
}

fn querySize(real: ?GetSizeFn, glfw_window: ?*anyopaque) Size {
    var size: Size = .{};
    if (real) |get| get(glfw_window, &size.width, &size.height);
    return size;
}

// window sizes are in screen units, which differ from pixels when scaled
fn forcedWindowSize(glfw_window: ?*anyopaque, size: Size) Size {
    const framebuffer = realFramebufferSize(glfw_window);
    const window = realWindowSize(glfw_window);
    if (framebuffer.width == 0 or framebuffer.height == 0) return size;
    return .{
        .width = @divTrunc(size.width * window.width, framebuffer.width),
        .height = @divTrunc(size.height * window.height, framebuffer.height),
    };
}

fn writeSize(size: Size, width: ?*c_int, height: ?*c_int) void {
    if (width) |pointer| pointer.* = size.width;
    if (height) |pointer| pointer.* = size.height;
}

// real resizes are hidden from the game while a resolution is forced
fn framebufferSizeCallback(glfw_window: ?*anyopaque, width: c_int, height: c_int) callconv(.c) void {
    if (forced != null) return;
    if (game_framebuffer_size_callback) |callback| callback(glfw_window, width, height);
}

fn windowSizeCallback(glfw_window: ?*anyopaque, width: c_int, height: c_int) callconv(.c) void {
    if (forced != null) return;
    if (game_window_size_callback) |callback| callback(glfw_window, width, height);
}
