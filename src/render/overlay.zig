const std = @import("std");
const gl = @import("gl.zig");
const log = @import("../main.zig").log;
const config = @import("../config.zig");

pub const max_recolors = 8;
const font_cols = 16;
const font_w = font_cols * 8;
const font_h = 128 / font_cols * 8;

pub const Rect = struct { x: gl.Int, y: gl.Int, w: gl.Int, h: gl.Int };
pub const Point = struct { x: gl.Int, y: gl.Int };
pub const Capture = struct { tex: gl.Uint, w: gl.Int, h: gl.Int };

pub const Recolor = struct { from: [4]f32, to: [4]f32 };

pub const Mirror = struct {
    source: Rect,
    target: Rect,
    recolor: []const Recolor = &.{},
    tolerance: f32 = 0.01,
};

pub const Image = struct { path: [:0]const u8, target: Rect };

pub const Label = struct {
    text: []const u8,
    target: Point,
    size: gl.Int = 16,
    color: [4]f32 = .{ 1, 1, 1, 1 },
};

// tex is 0 if it didn't load
const Texture = struct { path: []const u8, tex: gl.Uint, w: gl.Int, h: gl.Int };

const Shader = struct {
    program: gl.Uint,
    vao: gl.Uint,
    vbo: gl.Uint,
    u_size: gl.Int,
    u_tex: gl.Int,
    u_color: gl.Int,
    u_recolor_count: gl.Int,
    u_recolor_from: gl.Int,
    u_recolor_to: gl.Int,
    u_tolerance: gl.Int,
};

extern fn stbi_load(path: [*:0]const u8, x: *c_int, y: *c_int, comp: *c_int, req_comp: c_int) ?[*]u8;
extern fn stbi_image_free(data: ?*anyopaque) void;
extern fn stbi_failure_reason() ?[*:0]const u8;
extern fn stbi_set_flip_vertically_on_load(flag: c_int) void;
extern const font8x8_basic: [128][8]u8;

var textures: std.ArrayList(Texture) = .empty;
var shader: ?Shader = null;
var font: gl.Uint = 0;

pub fn init() void {
    shader = shaderCreate() catch |err| {
        log("overlay disabled: {s}", .{@errorName(err)});
        return;
    };
    loadImages();
    font = fontCreate();
}

// also after reloads, so edited image files show up
pub fn loadImages() void {
    if (shader == null) return;
    for (textures.items) |*t| gl.destroy(gl.deleteTextures, &t.tex);
    textures.clearRetainingCapacity();
    for (config.current.modes) |m| for (m.images) |img| {
        if (textureOf(img.path) != null) continue;
        // failed loads are kept so they're only logged once
        const t = imageLoad(img.path) orelse Texture{ .path = img.path, .tex = 0, .w = 0, .h = 0 };
        textures.append(std.heap.c_allocator, t) catch {};
    };
}

pub fn draw(win_w: gl.Int, win_h: gl.Int, capture: ?Capture, mode: *const config.Mode) void {
    const s = shader orelse return;
    gl.viewport(0, 0, win_w, win_h);
    gl.disable(gl.DEPTH_TEST);
    gl.disable(gl.CULL_FACE);
    gl.disable(gl.STENCIL_TEST);
    gl.useProgram(s.program);
    gl.uniform2f(s.u_size, @floatFromInt(win_w), @floatFromInt(win_h));
    gl.uniform1i(s.u_tex, 0);
    gl.uniform4f(s.u_color, 1, 1, 1, 1);
    gl.uniform1i(s.u_recolor_count, 0);
    gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindVertexArray(s.vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, s.vbo);

    gl.disable(gl.BLEND);
    // mirrors read the forced resolution, so wait until it's applied
    if (capture) |c| if (mode.resolution) |r| if (c.w == r.w and c.h == r.h) {
        for (mode.mirrors) |m| mirrorRender(m, c);
    };

    gl.enable(gl.BLEND);
    for (mode.images) |img| imageRender(img);
    for (mode.labels) |label| labelRender(label);
}

fn textureOf(path: []const u8) ?Texture {
    for (textures.items) |t| if (std.mem.eql(u8, t.path, path)) return t;
    return null;
}

fn imageRender(img: Image) void {
    const t = textureOf(img.path) orelse return;
    if (t.tex == 0) return;
    rectDraw(t.tex, t.w, t.h, .{ .x = 0, .y = 0, .w = t.w, .h = t.h }, img.target);
}

fn labelRender(t: Label) void {
    gl.uniform4f(shader.?.u_color, t.color[0], t.color[1], t.color[2], t.color[3]);
    defer gl.uniform4f(shader.?.u_color, 1, 1, 1, 1);
    gl.bindTexture(gl.TEXTURE_2D, font);

    var batch: [64][6][4]f32 = undefined;
    var n: usize = 0;
    var x = t.target.x;
    var y = t.target.y;
    for (t.text) |c| {
        if (c == '\n') {
            x = t.target.x;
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
    if (m.recolor.len == 0) return rectDraw(capture.tex, capture.w, capture.h, m.source, m.target);

    const recolors = m.recolor[0..@min(m.recolor.len, max_recolors)];
    var from: [max_recolors][3]f32 = undefined;
    var to: [max_recolors][4]f32 = undefined;
    for (recolors, from[0..recolors.len], to[0..recolors.len]) |r, *f, *t| {
        f.* = r.from[0..3].*;
        t.* = r.to;
    }

    const s = shader.?;
    const n: gl.Int = @intCast(recolors.len);
    gl.uniform1i(s.u_recolor_count, n);
    gl.uniform3fv(s.u_recolor_from, n, @ptrCast(&from));
    gl.uniform4fv(s.u_recolor_to, n, @ptrCast(&to));
    gl.uniform1f(s.u_tolerance, m.tolerance);
    gl.enable(gl.BLEND);
    rectDraw(capture.tex, capture.w, capture.h, m.source, m.target);
    gl.disable(gl.BLEND);
    gl.uniform1i(s.u_recolor_count, 0);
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

fn imageLoad(path: [:0]const u8) ?Texture {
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
    return .{ .path = path, .tex = tex, .w = w, .h = h };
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
        .u_recolor_count = gl.getUniformLocation(program, "recolor_count"),
        .u_recolor_from = gl.getUniformLocation(program, "recolor_from"),
        .u_recolor_to = gl.getUniformLocation(program, "recolor_to"),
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
const vs_legacy = @embedFile("shaders/legacy.vert.glsl");
const fs_legacy = @embedFile("shaders/legacy.frag.glsl");
const vs_core = @embedFile("shaders/core.vert.glsl");
const fs_core = @embedFile("shaders/core.frag.glsl");
