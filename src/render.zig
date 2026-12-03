const hooks = @import("hooks.zig");
const config = @import("config.zig");
const modes = @import("modes.zig");
const events = @import("events.zig");
const input = @import("input.zig");
const log = @import("main.zig").log;
pub const gl = @import("render/gl.zig");
pub const window = @import("render/window.zig");
pub const overlay = @import("render/overlay.zig");
pub const resolution = @import("render/resolution.zig");

const SwapFn = *const fn (?*anyopaque) callconv(.c) void;

pub var real_swap: ?SwapFn = null;

var init_state: enum { pending, ready, failed } = .pending;

pub const State = struct {
    program: gl.Uint,
    vao: gl.Uint,
    draw_fb: gl.Uint,
    read_fb: gl.Uint,
    active_texture: gl.Enum,
    texture: gl.Uint,
    array_buffer: gl.Uint,
    renderbuffer: gl.Uint,
    viewport: [4]gl.Int,
    blend_func: [4]gl.Enum,
    clear_color: [4]f32,
    color_mask: [4]u8,
    blend: bool,
    depth: bool,
    cull: bool,
    scissor: bool,
    stencil: bool,

    pub fn save() State {
        var s: State = undefined;
        s.program = gl.getUint(gl.CURRENT_PROGRAM);
        s.vao = gl.getUint(gl.VERTEX_ARRAY_BINDING);
        s.draw_fb = gl.getUint(gl.DRAW_FRAMEBUFFER_BINDING);
        s.read_fb = gl.getUint(gl.READ_FRAMEBUFFER_BINDING);
        s.active_texture = gl.getUint(gl.ACTIVE_TEXTURE);
        gl.activeTexture(gl.TEXTURE0);
        s.texture = gl.getUint(gl.TEXTURE_BINDING_2D);
        s.array_buffer = gl.getUint(gl.ARRAY_BUFFER_BINDING);
        s.renderbuffer = gl.getUint(gl.RENDERBUFFER_BINDING);
        gl.getIntegerv(gl.VIEWPORT, &s.viewport);
        s.blend_func = .{
            gl.getUint(gl.BLEND_SRC_RGB),
            gl.getUint(gl.BLEND_DST_RGB),
            gl.getUint(gl.BLEND_SRC_ALPHA),
            gl.getUint(gl.BLEND_DST_ALPHA),
        };
        gl.getFloatv(gl.COLOR_CLEAR_VALUE, &s.clear_color);
        gl.getBooleanv(gl.COLOR_WRITEMASK, &s.color_mask);
        s.blend = gl.enabled(gl.BLEND);
        s.depth = gl.enabled(gl.DEPTH_TEST);
        s.cull = gl.enabled(gl.CULL_FACE);
        s.scissor = gl.enabled(gl.SCISSOR_TEST);
        s.stencil = gl.enabled(gl.STENCIL_TEST);
        return s;
    }

    pub fn restore(s: State) void {
        gl.useProgram(s.program);
        gl.bindVertexArray(s.vao);
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, s.draw_fb);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, s.read_fb);
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, s.texture);
        gl.activeTexture(s.active_texture);
        gl.bindBuffer(gl.ARRAY_BUFFER, s.array_buffer);
        gl.bindRenderbuffer(gl.RENDERBUFFER, s.renderbuffer);
        gl.viewport(s.viewport[0], s.viewport[1], s.viewport[2], s.viewport[3]);
        gl.blendFuncSeparate(s.blend_func[0], s.blend_func[1], s.blend_func[2], s.blend_func[3]);
        gl.clearColor(s.clear_color[0], s.clear_color[1], s.clear_color[2], s.clear_color[3]);
        gl.colorMask(s.color_mask[0], s.color_mask[1], s.color_mask[2], s.color_mask[3]);
        gl.setEnabled(gl.BLEND, s.blend);
        gl.setEnabled(gl.DEPTH_TEST, s.depth);
        gl.setEnabled(gl.CULL_FACE, s.cull);
        gl.setEnabled(gl.SCISSOR_TEST, s.scissor);
        gl.setEnabled(gl.STENCIL_TEST, s.stencil);
    }
};

pub fn swapBuffers(win: ?*anyopaque) callconv(.c) void {
    // gl functions only exist after game context fully loads
    if (init_state == .pending) init_state = if (init()) .ready else .failed;
    const ready = init_state == .ready;
    if (ready and config.update()) overlay.loadImages();
    if (ready) {
        const size = window.realFbSize(win);
        present(size.w, size.h);
    }
    if (@atomicLoad(?SwapFn, &real_swap, .acquire)) |swap| swap(win);
    // resize between frames
    if (ready) {
        modes.applyPending();
        window.applyPending(win);
        input.update();
        events.update();
    }
}

fn init() bool {
    const gp = hooks.real_get_proc orelse return false;
    gl.load(gp) catch |err| {
        log("render init failed: {s}", .{@errorName(err)});
        return false;
    };
    // binds must reach real framebuffer 0
    if (resolution.real_bind_fb) |f| gl.bindFramebuffer = f;
    config.load();
    overlay.init();
    log("render ready", .{});
    return true;
}

fn present(win_w: gl.Int, win_h: gl.Int) void {
    const saved = State.save();
    defer saved.restore();

    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, 0);
    gl.disable(gl.SCISSOR_TEST);
    gl.colorMask(1, 1, 1, 1);

    const virtual = resolution.current();
    if (virtual) |t| {
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, t.fbo);
        gl.clearColor(0, 0, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        const x = @divTrunc(win_w - t.w, 2);
        const y = @divTrunc(win_h - t.h, 2);
        gl.blitFramebuffer(0, 0, t.w, t.h, x, y, x + t.w, y + t.h, gl.COLOR_BUFFER_BIT, gl.NEAREST);
    }

    const capture: ?overlay.Capture = if (virtual) |t| .{ .tex = t.tex, .w = t.w, .h = t.h } else null;
    overlay.draw(win_w, win_h, capture, modes.current());
}
