const std = @import("std");
const hooks = @import("hooks.zig");
const game = @import("game.zig");
const config = @import("config.zig");
const modes = @import("modes.zig");
const events = @import("events.zig");
const input = @import("input.zig");
const log = std.log.scoped(.render);
pub const gl = @import("render/gl.zig");
pub const overlay = @import("render/overlay.zig");
pub const resolution = @import("render/resolution.zig");

const SwapBuffersFn = *const fn (?*anyopaque) callconv(.c) void;

pub var real_swap_buffers: ?SwapBuffersFn = null;

var init_state: enum { pending, ready, failed } = .pending;

// re-placing all things that the render code touches
pub const GlState = struct {
    program: gl.Uint,
    vertex_array: gl.Uint,
    draw_framebuffer: gl.Uint,
    read_framebuffer: gl.Uint,
    active_texture: gl.Enum,
    texture: gl.Uint,
    array_buffer: gl.Uint,
    renderbuffer: gl.Uint,
    viewport: [4]gl.Int,
    blend_function: [4]gl.Enum,
    clear_color: [4]f32,
    color_mask: [4]u8,
    blend: bool,
    depth_test: bool,
    cull_face: bool,
    scissor_test: bool,
    stencil_test: bool,

    pub fn save() GlState {
        var saved: GlState = undefined;
        saved.program = gl.getUint(gl.CURRENT_PROGRAM);
        saved.vertex_array = gl.getUint(gl.VERTEX_ARRAY_BINDING);
        saved.draw_framebuffer = gl.getUint(gl.DRAW_FRAMEBUFFER_BINDING);
        saved.read_framebuffer = gl.getUint(gl.READ_FRAMEBUFFER_BINDING);
        saved.active_texture = gl.getUint(gl.ACTIVE_TEXTURE);
        gl.activeTexture(gl.TEXTURE0);
        saved.texture = gl.getUint(gl.TEXTURE_BINDING_2D);
        saved.array_buffer = gl.getUint(gl.ARRAY_BUFFER_BINDING);
        saved.renderbuffer = gl.getUint(gl.RENDERBUFFER_BINDING);
        gl.getIntegerv(gl.VIEWPORT, &saved.viewport);
        saved.blend_function = .{
            gl.getUint(gl.BLEND_SRC_RGB),
            gl.getUint(gl.BLEND_DST_RGB),
            gl.getUint(gl.BLEND_SRC_ALPHA),
            gl.getUint(gl.BLEND_DST_ALPHA),
        };
        gl.getFloatv(gl.COLOR_CLEAR_VALUE, &saved.clear_color);
        gl.getBooleanv(gl.COLOR_WRITEMASK, &saved.color_mask);
        saved.blend = gl.enabled(gl.BLEND);
        saved.depth_test = gl.enabled(gl.DEPTH_TEST);
        saved.cull_face = gl.enabled(gl.CULL_FACE);
        saved.scissor_test = gl.enabled(gl.SCISSOR_TEST);
        saved.stencil_test = gl.enabled(gl.STENCIL_TEST);
        return saved;
    }

    pub fn restore(saved: GlState) void {
        gl.useProgram(saved.program);
        gl.bindVertexArray(saved.vertex_array);
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, saved.draw_framebuffer);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, saved.read_framebuffer);
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, saved.texture);
        gl.activeTexture(saved.active_texture);
        gl.bindBuffer(gl.ARRAY_BUFFER, saved.array_buffer);
        gl.bindRenderbuffer(gl.RENDERBUFFER, saved.renderbuffer);
        gl.viewport(saved.viewport[0], saved.viewport[1], saved.viewport[2], saved.viewport[3]);
        const blend = saved.blend_function;
        gl.blendFuncSeparate(blend[0], blend[1], blend[2], blend[3]);
        const clear = saved.clear_color;
        gl.clearColor(clear[0], clear[1], clear[2], clear[3]);
        const mask = saved.color_mask;
        gl.colorMask(mask[0], mask[1], mask[2], mask[3]);
        gl.setEnabled(gl.BLEND, saved.blend);
        gl.setEnabled(gl.DEPTH_TEST, saved.depth_test);
        gl.setEnabled(gl.CULL_FACE, saved.cull_face);
        gl.setEnabled(gl.SCISSOR_TEST, saved.scissor_test);
        gl.setEnabled(gl.STENCIL_TEST, saved.stencil_test);
    }
};

pub fn swapBuffers(glfw_window: ?*anyopaque) callconv(.c) void {
    // gl functions only exist once the game's context is current
    if (init_state == .pending) init_state = if (init()) .ready else .failed;
    const ready = init_state == .ready;
    if (ready and config.update()) overlay.loadImages();
    if (ready) present(resolution.realFramebufferSize(glfw_window));
    if (@atomicLoad(?SwapBuffersFn, &real_swap_buffers, .acquire)) |real| real(glfw_window);
    // between frames, so a resize never lands mid frame
    if (ready) {
        modes.applyPending();
        resolution.applyPending(glfw_window);
        input.update();
        events.update();
    }
}

fn init() bool {
    const get_proc_address = hooks.real_get_proc_address orelse return false;
    gl.load(get_proc_address) catch |err| {
        log.err("disabled, {s}", .{@errorName(err)});
        return false;
    };
    // binds have to reach the real framebuffer 0
    if (resolution.real_bind_framebuffer) |real| gl.bindFramebuffer = real;
    config.load();
    game.start();
    overlay.init();
    log.info("ready", .{});
    return true;
}

fn present(window_size: resolution.Size) void {
    const saved = GlState.save();
    defer saved.restore();

    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, 0);
    gl.disable(gl.SCISSOR_TEST);
    gl.colorMask(1, 1, 1, 1);

    const target = resolution.currentTarget();
    if (target) |forced| {
        const texture = forced.texture;
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, forced.framebuffer);
        gl.clearColor(0, 0, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        const x = @divTrunc(window_size.width - texture.width, 2);
        const y = @divTrunc(window_size.height - texture.height, 2);
        gl.blitFramebuffer(0, 0, texture.width, texture.height, x, y, x + texture.width, y + texture.height, gl.COLOR_BUFFER_BIT, gl.NEAREST);
    }

    overlay.draw(window_size, if (target) |forced| forced.texture else null, modes.current());
}
