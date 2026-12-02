const gl = @import("gl.zig");
const log = @import("main.zig").log;

pub const Rect = struct { x: gl.Int, y: gl.Int, w: gl.Int, h: gl.Int };
pub const Capture = struct { tex: gl.Uint, w: gl.Int, h: gl.Int };

const Mirror = struct {
    from: Rect,
    to: Rect,
    res_w: gl.Int,
    res_h: gl.Int,
};

const Shader = struct {
    program: gl.Uint,
    vao: gl.Uint,
    vbo: gl.Uint,
    u_size: gl.Int,
    u_tex: gl.Int,
};

var shader: ?Shader = null;

const mirrors = [_]Mirror{
    .{
        .from = .{ .x = 162, .y = 7902, .w = 60, .h = 580 },
        .to = .{ .x = 30, .y = 340, .w = 700, .h = 400 },
        .res_w = 384,
        .res_h = 16384,
    },
};

pub fn init() void {
    shader = shaderCreate() catch |err| {
        log("overlay disabled: {s}", .{@errorName(err)});
        return;
    };
}

pub fn draw(win_w: gl.Int, win_h: gl.Int, capture: ?Capture) void {
    const s = shader orelse return;
    gl.viewport(0, 0, win_w, win_h);
    gl.disable(gl.DEPTH_TEST);
    gl.disable(gl.CULL_FACE);
    gl.disable(gl.STENCIL_TEST);
    gl.useProgram(s.program);
    gl.uniform2f(s.u_size, @floatFromInt(win_w), @floatFromInt(win_h));
    gl.uniform1i(s.u_tex, 0);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindVertexArray(s.vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, s.vbo);

    gl.disable(gl.BLEND);
    if (capture) |c| for (mirrors) |m| mirrorRender(m, c);
}

fn mirrorRender(m: Mirror, capture: Capture) void {
    if (m.res_w != capture.w or m.res_h != capture.h) return;
    rectDraw(capture.tex, capture.w, capture.h, m.from, m.to);
}

fn rectDraw(tex: gl.Uint, tex_w: gl.Int, tex_h: gl.Int, from: Rect, to: Rect) void {
    const tw: f32 = @floatFromInt(tex_w);
    const th: f32 = @floatFromInt(tex_h);
    const x0: f32 = @floatFromInt(to.x);
    const y0: f32 = @floatFromInt(to.y);
    const x1: f32 = @floatFromInt(to.x + to.w);
    const y1: f32 = @floatFromInt(to.y + to.h);
    const s0 = @as(f32, @floatFromInt(from.x)) / tw;
    const s1 = @as(f32, @floatFromInt(from.x + from.w)) / tw;
    const t0 = 1.0 - @as(f32, @floatFromInt(from.y)) / th;
    const t1 = 1.0 - @as(f32, @floatFromInt(from.y + from.h)) / th;
    const verts = [_]f32{
        x0, y0, s0, t0,
        x1, y0, s1, t0,
        x0, y1, s0, t1,
        x1, y1, s1, t1,
    };
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.bufferData(gl.ARRAY_BUFFER, @sizeOf(@TypeOf(verts)), &verts, gl.STREAM_DRAW);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
}

fn shaderCreate() !Shader {
    const core = gl.isCore();
    const program = try gl.compile(
        if (core) vs_core else vs_legacy,
        if (core) fs_core else fs_legacy,
        &.{ "pos", "uv" },
    );

    const saved_vao = gl.getUint(gl.VERTEX_ARRAY_BINDING);
    const saved_vbo = gl.getUint(gl.ARRAY_BUFFER_BINDING);
    defer {
        gl.bindVertexArray(saved_vao);
        gl.bindBuffer(gl.ARRAY_BUFFER, saved_vbo);
    }

    const s: Shader = .{
        .program = program,
        .vao = gl.create(gl.genVertexArrays),
        .vbo = gl.create(gl.genBuffers),
        .u_size = gl.getUniformLocation(program, "size"),
        .u_tex = gl.getUniformLocation(program, "tex"),
    };
    gl.bindVertexArray(s.vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, s.vbo);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, 0, 4 * @sizeOf(f32), null);
    gl.vertexAttribPointer(1, 2, gl.FLOAT, 0, 4 * @sizeOf(f32), @ptrFromInt(2 * @sizeOf(f32)));
    gl.enableVertexAttribArray(0);
    gl.enableVertexAttribArray(1);
    return s;
}

// 1.16 and older use a compatibility layer of sorts?
const vs_legacy =
    \\#version 120
    \\attribute vec2 pos;
    \\attribute vec2 uv;
    \\uniform vec2 size;
    \\varying vec2 f_uv;
    \\void main() {
    \\    gl_Position = vec4(pos.x / size.x * 2.0 - 1.0, 1.0 - pos.y / size.y * 2.0, 0.0, 1.0);
    \\    f_uv = uv;
    \\}
;

const fs_legacy =
    \\#version 120
    \\uniform sampler2D tex;
    \\varying vec2 f_uv;
    \\void main() { gl_FragColor = texture2D(tex, f_uv); }
;

const vs_core =
    \\#version 150
    \\in vec2 pos;
    \\in vec2 uv;
    \\uniform vec2 size;
    \\out vec2 f_uv;
    \\void main() {
    \\    gl_Position = vec4(pos.x / size.x * 2.0 - 1.0, 1.0 - pos.y / size.y * 2.0, 0.0, 1.0);
    \\    f_uv = uv;
    \\}
;

const fs_core =
    \\#version 150
    \\uniform sampler2D tex;
    \\in vec2 f_uv;
    \\out vec4 frag;
    \\void main() { frag = texture(tex, f_uv); }
;
