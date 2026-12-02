const gl = @import("gl.zig");
const log = @import("main.zig").log;

pub const InitState = enum { pending, ready, failed };

const State = struct {
    program: gl.Uint,
    vao: gl.Uint,
    draw_fb: gl.Uint,
    viewport: [4]gl.Int,
    blend_func: [4]gl.Enum,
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
        gl.getIntegerv(gl.VIEWPORT, &s.viewport);
        s.blend_func = .{
            gl.getUint(gl.BLEND_SRC_RGB),
            gl.getUint(gl.BLEND_DST_RGB),
            gl.getUint(gl.BLEND_SRC_ALPHA),
            gl.getUint(gl.BLEND_DST_ALPHA),
        };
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
        gl.viewport(s.viewport[0], s.viewport[1], s.viewport[2], s.viewport[3]);
        gl.blendFuncSeparate(s.blend_func[0], s.blend_func[1], s.blend_func[2], s.blend_func[3]);
        gl.setEnabled(gl.BLEND, s.blend);
        gl.setEnabled(gl.DEPTH_TEST, s.depth);
        gl.setEnabled(gl.CULL_FACE, s.cull);
        gl.setEnabled(gl.SCISSOR_TEST, s.scissor);
        gl.setEnabled(gl.STENCIL_TEST, s.stencil);
    }
};

pub var init_state: InitState = .pending;
var program: gl.Uint = 0;
var quad_vao: gl.Uint = 0;
var u_size: gl.Int = -1;
var u_color: gl.Int = -1;

pub fn init(gp: gl.GetProcFn) !void {
    try gl.load(gp);
    const core = gl.isCore();
    program = try link(if (core) vs_core else vs_legacy, if (core) fs_core else fs_legacy);
    u_size = gl.getUniformLocation(program, "size");
    u_color = gl.getUniformLocation(program, "color");

    const saved_vao = gl.getUint(gl.VERTEX_ARRAY_BINDING);
    const saved_vbo = gl.getUint(gl.ARRAY_BUFFER_BINDING);
    defer {
        gl.bindVertexArray(saved_vao);
        gl.bindBuffer(gl.ARRAY_BUFFER, saved_vbo);
    }

    quad_vao = gl.create(gl.genVertexArrays);
    const vbo = gl.create(gl.genBuffers);
    gl.bindVertexArray(quad_vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, vbo);
    const quad = [_]f32{ 100, 100, 300, 100, 100, 300, 300, 300 };
    gl.bufferData(gl.ARRAY_BUFFER, @sizeOf(@TypeOf(quad)), &quad, gl.STATIC_DRAW);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, 0, 0, null);
    gl.enableVertexAttribArray(0);
}

pub fn drawQuad(w: gl.Int, h: gl.Int) void {
    const saved = State.save();
    defer saved.restore();

    gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER, 0);
    gl.viewport(0, 0, w, h);
    gl.disable(gl.DEPTH_TEST);
    gl.disable(gl.CULL_FACE);
    gl.disable(gl.SCISSOR_TEST);
    gl.disable(gl.STENCIL_TEST);
    gl.enable(gl.BLEND);
    gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.useProgram(program);
    gl.uniform2f(u_size, @floatFromInt(w), @floatFromInt(h));
    gl.uniform4f(u_color, 1.0, 0.5, 0.1, 0.8);
    gl.bindVertexArray(quad_vao);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
}

fn compile(kind: gl.Enum, src: [*:0]const u8) !gl.Uint {
    const sh = gl.createShader(kind);
    gl.shaderSource(sh, 1, @ptrCast(&src), null);
    gl.compileShader(sh);
    var ok: gl.Int = 0;
    gl.getShaderiv(sh, gl.COMPILE_STATUS, &ok);
    if (ok != 0) return sh;

    var buf: [512]u8 = undefined;
    var len: gl.Int = 0;
    gl.getShaderInfoLog(sh, buf.len, &len, &buf);
    log("shader compile failed: {s}", .{buf[0..@intCast(len)]});
    gl.deleteShader(sh);
    return error.ShaderCompile;
}

fn link(vs_src: [*:0]const u8, fs_src: [*:0]const u8) !gl.Uint {
    const vs = try compile(gl.VERTEX_SHADER, vs_src);
    defer gl.deleteShader(vs);
    const fs = try compile(gl.FRAGMENT_SHADER, fs_src);
    defer gl.deleteShader(fs);

    const p = gl.createProgram();
    gl.attachShader(p, vs);
    gl.attachShader(p, fs);
    gl.bindAttribLocation(p, 0, "pos");
    gl.linkProgram(p);
    var ok: gl.Int = 0;
    gl.getProgramiv(p, gl.LINK_STATUS, &ok);
    if (ok != 0) return p;

    var buf: [512]u8 = undefined;
    var len: gl.Int = 0;
    gl.getProgramInfoLog(p, buf.len, &len, &buf);
    log("program link failed: {s}", .{buf[0..@intCast(len)]});
    return error.ProgramLink;
}

// 1.16 and older use a compatibility layer of sorts?
const vs_legacy =
    \\#version 120
    \\attribute vec2 pos;
    \\uniform vec2 size;
    \\void main() { gl_Position = vec4(pos.x / size.x * 2.0 - 1.0, 1.0 - pos.y / size.y * 2.0, 0.0, 1.0); }
;

const fs_legacy =
    \\#version 120
    \\uniform vec4 color;
    \\void main() { gl_FragColor = color; }
;

const vs_core =
    \\#version 150
    \\in vec2 pos;
    \\uniform vec2 size;
    \\void main() { gl_Position = vec4(pos.x / size.x * 2.0 - 1.0, 1.0 - pos.y / size.y * 2.0, 0.0, 1.0); }
;

const fs_core =
    \\#version 150
    \\uniform vec4 color;
    \\out vec4 frag;
    \\void main() { frag = color; }
;
