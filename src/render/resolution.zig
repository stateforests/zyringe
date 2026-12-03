const gl = @import("gl.zig");
const State = @import("../render.zig").State;

pub const Target = struct {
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

var virtual: ?Target = null;

pub fn bindFramebufferHook(target: gl.Enum, fb: gl.Uint) callconv(.c) void {
    if (real_bind_fb) |f| f(target, redirect(fb));
}

pub fn bindFramebufferExtHook(target: gl.Enum, fb: gl.Uint) callconv(.c) void {
    if (real_bind_fb_ext) |f| f(target, redirect(fb));
}

pub fn set(w: gl.Int, h: gl.Int) !void {
    const next: ?Target = if (w == 0 and h == 0) null else try Target.init(w, h);
    const old_fbo = redirect(0);
    const new_fbo = if (next) |t| t.fbo else 0;
    if (gl.getUint(gl.DRAW_FRAMEBUFFER_BINDING) == old_fbo) gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, new_fbo);
    if (gl.getUint(gl.READ_FRAMEBUFFER_BINDING) == old_fbo) gl.bindFramebuffer(gl.READ_FRAMEBUFFER, new_fbo);
    if (virtual) |*t| t.deinit();
    virtual = next;
}

// null when not forced
pub fn current() ?Target {
    return virtual;
}

// game draws to framebuffer 0, redirect to the fake target to force res
fn redirect(fb: gl.Uint) gl.Uint {
    if (fb != 0) return fb;
    return if (virtual) |t| t.fbo else 0;
}
