const std = @import("std");
const gl = @import("gl.zig");
const log = @import("main.zig").log;

const max_keys = 8;
const font_cols = 16;
const font_w = font_cols * 8;
const font_h = 128 / font_cols * 8;

pub const Rect = struct { x: gl.Int, y: gl.Int, w: gl.Int, h: gl.Int };
pub const Capture = struct { tex: gl.Uint, w: gl.Int, h: gl.Int };

const Image = struct {
    tex: gl.Uint,
    w: gl.Int,
    h: gl.Int,
    at: Rect,
};

const Text = struct {
    str: []const u8,
    x: gl.Int,
    y: gl.Int,
    size: gl.Int,
    color: [4]f32,
};

const Key = struct { match: [4]f32, color: [4]f32 };

const Mirror = struct {
    from: Rect,
    to: Rect,
    res_w: gl.Int,
    res_h: gl.Int,
    keys: []const Key = &.{},
    tolerance: f32 = 0.01,
};

const Shader = struct {
    program: gl.Uint,
    vao: gl.Uint,
    vbo: gl.Uint,
    u_size: gl.Int,
    u_tex: gl.Int,
    u_color: gl.Int,
    u_key_count: gl.Int,
    u_key_match: gl.Int,
    u_key_color: gl.Int,
    u_tolerance: gl.Int,
};

extern fn stbi_load(path: [*:0]const u8, x: *c_int, y: *c_int, comp: *c_int, req_comp: c_int) ?[*]u8;
extern fn stbi_image_free(data: ?*anyopaque) void;
extern fn stbi_failure_reason() ?[*:0]const u8;
extern fn stbi_set_flip_vertically_on_load(flag: c_int) void;
extern const font8x8_basic: [128][8]u8;

var images: [image_paths.len]?Image = @splat(null);
var shader: ?Shader = null;
var font: gl.Uint = 0;

const mirrors = [_]Mirror{
    .{
        .from = .{ .x = 162, .y = 7902, .w = 60, .h = 580 },
        .to = .{ .x = 30, .y = 340, .w = 700, .h = 400 },
        .res_w = 384,
        .res_h = 16384,
    },
    .{
        .from = .{ .x = 44, .y = 15964, .w = 340, .h = 200 },
        .to = .{ .x = 1180, .y = 340, .w = 680, .h = 400 },
        .res_w = 384,
        .res_h = 16384,
        .keys = &.{
            .{ .match = hex("#e446c4"), .color = hex("#e446c4") },
            .{ .match = hex("#ec6e4e"), .color = hex("#ec6e4e") },
            .{ .match = hex("#46ce66"), .color = hex("#46ce66") },
        },
    },
};

const image_paths = [_]struct { path: []const u8, at: Rect }{
    .{ .path = ".config/zyringe/test.png", .at = .{ .x = 30, .y = 30, .w = 100, .h = 100 } },
};

const texts = [_]Text{
    .{ .str = "zyringe", .x = 30, .y = 150, .size = 24, .color = .{ 1, 1, 1, 1 } },
    .{ .str = "the quick brown fox\njumps over the lazy dog", .x = 30, .y = 190, .size = 16, .color = .{ 1, 0.8, 0.2, 1 } },
};

pub fn init() void {
    shader = shaderCreate() catch |err| {
        log("overlay disabled: {s}", .{@errorName(err)});
        return;
    };
    for (image_paths, &images) |spec, *img| img.* = imageLoad(spec.path, spec.at);
    font = fontCreate();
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
    gl.uniform4f(s.u_color, 1, 1, 1, 1);
    gl.uniform1i(s.u_key_count, 0);
    gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindVertexArray(s.vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, s.vbo);

    gl.disable(gl.BLEND);
    if (capture) |c| for (mirrors) |m| mirrorRender(m, c);

    gl.enable(gl.BLEND);
    for (images) |maybe_img| if (maybe_img) |img| imageRender(img);
    for (texts) |t| textRender(t);
}

fn hex(comptime str: []const u8) [4]f32 {
    const v = std.fmt.parseInt(u32, str[1..], 16) catch @compileError("bad color " ++ str);
    const rgba = if (str.len == 7) v << 8 | 0xff else v;
    var out: [4]f32 = undefined;
    for (&out, 0..) |*c, i| c.* = @as(f32, @floatFromInt(rgba >> @intCast(24 - 8 * i) & 0xff)) / 255;
    return out;
}

fn imageRender(img: Image) void {
    rectDraw(img.tex, img.w, img.h, .{ .x = 0, .y = 0, .w = img.w, .h = img.h }, img.at);
}

fn textRender(t: Text) void {
    gl.uniform4f(shader.?.u_color, t.color[0], t.color[1], t.color[2], t.color[3]);
    defer gl.uniform4f(shader.?.u_color, 1, 1, 1, 1);
    gl.bindTexture(gl.TEXTURE_2D, font);

    var batch: [64][6][4]f32 = undefined;
    var n: usize = 0;
    var x = t.x;
    var y = t.y;
    for (t.str) |c| {
        if (c == '\n') {
            x = t.x;
            y += t.size;
            continue;
        }
        const g: gl.Int = if (c < 128) c else '?';
        const glyph: Rect = .{ .x = @mod(g, font_cols) * 8, .y = @divTrunc(g, font_cols) * 8, .w = 8, .h = 8 };
        const q = quad(font_w, font_h, glyph, .{ .x = x, .y = y, .w = t.size, .h = t.size });
        batch[n] = .{ q[0], q[1], q[2], q[2], q[1], q[3] };
        n += 1;
        x += t.size;
        if (n == batch.len) {
            glyphsDraw(batch[0..n]);
            n = 0;
        }
    }
    glyphsDraw(batch[0..n]);
}

fn glyphsDraw(glyphs: []const [6][4]f32) void {
    if (glyphs.len == 0) return;
    gl.bufferData(gl.ARRAY_BUFFER, @intCast(@sizeOf([6][4]f32) * glyphs.len), glyphs.ptr, gl.STREAM_DRAW);
    gl.drawArrays(gl.TRIANGLES, 0, @intCast(6 * glyphs.len));
}

fn mirrorRender(m: Mirror, capture: Capture) void {
    if (m.res_w != capture.w or m.res_h != capture.h) return;
    if (m.keys.len == 0) return rectDraw(capture.tex, capture.w, capture.h, m.from, m.to);

    const keys = m.keys[0..@min(m.keys.len, max_keys)];
    var match: [max_keys][3]f32 = undefined;
    var color: [max_keys][4]f32 = undefined;
    for (keys, match[0..keys.len], color[0..keys.len]) |k, *mt, *c| {
        mt.* = k.match[0..3].*;
        c.* = k.color;
    }

    const s = shader.?;
    const n: gl.Int = @intCast(keys.len);
    gl.uniform1i(s.u_key_count, n);
    gl.uniform3fv(s.u_key_match, n, @ptrCast(&match));
    gl.uniform4fv(s.u_key_color, n, @ptrCast(&color));
    gl.uniform1f(s.u_tolerance, m.tolerance);
    gl.enable(gl.BLEND);
    rectDraw(capture.tex, capture.w, capture.h, m.from, m.to);
    gl.disable(gl.BLEND);
    gl.uniform1i(s.u_key_count, 0);
}

fn quad(tex_w: gl.Int, tex_h: gl.Int, from: Rect, to: Rect) [4][4]f32 {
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
    return .{
        .{ x0, y0, s0, t0 },
        .{ x1, y0, s1, t0 },
        .{ x0, y1, s0, t1 },
        .{ x1, y1, s1, t1 },
    };
}

fn rectDraw(tex: gl.Uint, tex_w: gl.Int, tex_h: gl.Int, from: Rect, to: Rect) void {
    const verts = quad(tex_w, tex_h, from, to);
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.bufferData(gl.ARRAY_BUFFER, @sizeOf(@TypeOf(verts)), &verts, gl.STREAM_DRAW);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
}

fn imageLoad(rel_path: []const u8, at: Rect) ?Image {
    const home = std.mem.span(std.c.getenv("HOME") orelse return null);
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const path = std.mem.printSentinel(&buf, "{s}/{s}", .{ home, rel_path }, 0) catch return null;

    var w: c_int = 0;
    var h: c_int = 0;
    var comp: c_int = 0;
    // gl textures start on bottom row
    stbi_set_flip_vertically_on_load(1);
    const pixels = stbi_load(path, &w, &h, &comp, 4) orelse {
        const reason = if (stbi_failure_reason()) |r| std.mem.span(r) else "unknown";
        log("can't load image {s}: {s}", .{ path, reason });
        return null;
    };
    defer stbi_image_free(pixels);

    const tex = textureCreate(w, h, pixels, gl.LINEAR);
    return .{ .tex = tex, .w = w, .h = h, .at = at };
}

fn fontCreate() gl.Uint {
    var pixels: [font_h][font_w][4]u8 = undefined;
    for (font8x8_basic, 0..) |glyph, g| {
        for (glyph, 0..) |row, gy| {
            for (0..8) |gx| {
                const on = (row >> @intCast(gx)) & 1 == 1;
                const px = (g % font_cols) * 8 + gx;
                const py = font_h - 1 - ((g / font_cols) * 8 + gy);
                pixels[py][px] = if (on) .{ 255, 255, 255, 255 } else .{ 255, 255, 255, 0 };
            }
        }
    }
    return textureCreate(font_w, font_h, &pixels, gl.NEAREST);
}

fn textureCreate(w: gl.Int, h: gl.Int, pixels: *const anyopaque, filter: gl.Int) gl.Uint {
    // unpack settings r never cleaned
    const unpack = [_]gl.Enum{ gl.UNPACK_ROW_LENGTH, gl.UNPACK_SKIP_ROWS, gl.UNPACK_SKIP_PIXELS, gl.UNPACK_ALIGNMENT };
    var saved: [unpack.len]gl.Int = undefined;
    for (unpack, &saved) |pname, *v| v.* = gl.getInt(pname);
    defer for (unpack, saved) |pname, v| gl.pixelStorei(pname, v);
    for (unpack) |pname| gl.pixelStorei(pname, if (pname == gl.UNPACK_ALIGNMENT) 4 else 0);

    const saved_tex = gl.getUint(gl.TEXTURE_BINDING_2D);
    defer gl.bindTexture(gl.TEXTURE_2D, saved_tex);

    const tex = gl.create(gl.genTextures);
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, filter);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, filter);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
    return tex;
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
        .u_color = gl.getUniformLocation(program, "color"),
        .u_key_count = gl.getUniformLocation(program, "key_count"),
        .u_key_match = gl.getUniformLocation(program, "key_match"),
        .u_key_color = gl.getUniformLocation(program, "key_color"),
        .u_tolerance = gl.getUniformLocation(program, "tolerance"),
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
    \\uniform vec4 color;
    \\uniform int key_count;
    \\uniform vec3 key_match[8];
    \\uniform vec4 key_color[8];
    \\uniform float tolerance;
    \\varying vec2 f_uv;
    \\void main() {
    \\    vec4 c = texture2D(tex, f_uv);
    \\    if (key_count == 0) {
    \\        gl_FragColor = c * color;
    \\        return;
    \\    }
    \\    gl_FragColor = vec4(0.0);
    \\    for (int i = 0; i < 8; i++) {
    \\        if (i >= key_count) break;
    \\        vec3 d = abs(c.rgb - key_match[i]);
    \\        if (max(max(d.r, d.g), d.b) <= tolerance) {
    \\            gl_FragColor = key_color[i];
    \\            break;
    \\        }
    \\    }
    \\}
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
    \\uniform vec4 color;
    \\uniform int key_count;
    \\uniform vec3 key_match[8];
    \\uniform vec4 key_color[8];
    \\uniform float tolerance;
    \\in vec2 f_uv;
    \\out vec4 frag;
    \\void main() {
    \\    vec4 c = texture(tex, f_uv);
    \\    if (key_count == 0) {
    \\        frag = c * color;
    \\        return;
    \\    }
    \\    frag = vec4(0.0);
    \\    for (int i = 0; i < key_count; i++) {
    \\        vec3 d = abs(c.rgb - key_match[i]);
    \\        if (max(max(d.r, d.g), d.b) <= tolerance) {
    \\            frag = key_color[i];
    \\            break;
    \\        }
    \\    }
    \\}
;
