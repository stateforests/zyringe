const gl = @import("gl.zig");
const overlay = @import("overlay.zig");
const config = @import("config.zig");

pub const InitState = enum { pending, ready, failed };

const State = struct {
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

    fn save() State {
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

    fn restore(s: State) void {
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

const Target = struct {
    fbo: gl.Uint = 0,
    tex: gl.Uint = 0,
    depth: gl.Uint = 0,
    w: gl.Int = 0,
    h: gl.Int = 0,

    fn init(w: gl.Int, h: gl.Int) !Target {
        const max = @min(gl.getInt(gl.MAX_TEXTURE_SIZE), gl.getInt(gl.MAX_RENDERBUFFER_SIZE));
        if (w <= 0 or h <= 0 or w > max or h > max) return error.UnsupportedSize;

        const saved = State.save();
        defer saved.restore();

        var t: Target = .{ .w = w, .h = h };
        errdefer t.deinit();

        t.tex = gl.create(gl.genTextures);
        gl.bindTexture(gl.TEXTURE_2D, t.tex);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);

        t.depth = gl.create(gl.genRenderbuffers);
        gl.bindRenderbuffer(gl.RENDERBUFFER, t.depth);
        gl.renderbufferStorage(gl.RENDERBUFFER, gl.DEPTH24_STENCIL8, w, h);

        t.fbo = gl.create(gl.genFramebuffers);
        gl.bindFramebuffer(gl.FRAMEBUFFER, t.fbo);
        gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t.tex, 0);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.RENDERBUFFER, t.depth);
        if (gl.checkFramebufferStatus(gl.FRAMEBUFFER) != gl.FRAMEBUFFER_COMPLETE) return error.IncompleteFramebuffer;

        return t;
    }

    fn deinit(t: *Target) void {
        gl.destroy(gl.deleteFramebuffers, &t.fbo);
        gl.destroy(gl.deleteTextures, &t.tex);
        gl.destroy(gl.deleteRenderbuffers, &t.depth);
    }
};

pub const BindFbFn = *const fn (gl.Enum, gl.Uint) callconv(.c) void;

pub var real_bind_fb: ?BindFbFn = null;
pub var real_bind_fb_ext: ?BindFbFn = null;

pub var init_state: InitState = .pending;
var virtual: ?Target = null;

pub fn init(gp: gl.GetProcFn) !void {
    try gl.load(gp);
    // binds must reach real framebuffer 0
    if (real_bind_fb) |f| gl.bindFramebuffer = f;
    config.load();
    overlay.init();
}

pub fn bindFramebufferHook(target: gl.Enum, fb: gl.Uint) callconv(.c) void {
    if (real_bind_fb) |f| f(target, redirect(fb));
}

pub fn bindFramebufferExtHook(target: gl.Enum, fb: gl.Uint) callconv(.c) void {
    if (real_bind_fb_ext) |f| f(target, redirect(fb));
}

pub fn setResolution(w: gl.Int, h: gl.Int) !void {
    const next: ?Target = if (w == 0 and h == 0) null else try Target.init(w, h);
    const old_fbo = redirect(0);
    const new_fbo = if (next) |t| t.fbo else 0;
    if (gl.getUint(gl.DRAW_FRAMEBUFFER_BINDING) == old_fbo) gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, new_fbo);
    if (gl.getUint(gl.READ_FRAMEBUFFER_BINDING) == old_fbo) gl.bindFramebuffer(gl.READ_FRAMEBUFFER, new_fbo);
    if (virtual) |*t| t.deinit();
    virtual = next;
}

pub fn present(win_w: gl.Int, win_h: gl.Int) void {
    const saved = State.save();
    defer saved.restore();

    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, 0);
    gl.disable(gl.SCISSOR_TEST);
    gl.colorMask(1, 1, 1, 1);

    if (virtual) |t| {
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER, t.fbo);
        gl.clearColor(0, 0, 0, 1);
        gl.clear(gl.COLOR_BUFFER_BIT);
        const x = @divTrunc(win_w - t.w, 2);
        const y = @divTrunc(win_h - t.h, 2);
        gl.blitFramebuffer(0, 0, t.w, t.h, x, y, x + t.w, y + t.h, gl.COLOR_BUFFER_BIT, gl.NEAREST);
    }

    const capture: ?overlay.Capture = if (virtual) |t| .{ .tex = t.tex, .w = t.w, .h = t.h } else null;
    overlay.draw(win_w, win_h, capture);
}

// game draws to framebuffer 0, redirect to the fake target to force res
fn redirect(fb: gl.Uint) gl.Uint {
    if (fb != 0) return fb;
    return if (virtual) |t| t.fbo else 0;
}
