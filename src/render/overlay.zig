const std = @import("std");
const zstbi = @import("zstbi");
const gl = @import("gl.zig");
const font_glyphs = @import("font.zig").glyphs;
const config = @import("../config.zig");
const Size = @import("resolution.zig").Size;
const log = std.log.scoped(.overlay);

pub const max_recolors = 8;
// the font texture lays the 128 glyphs out 16 to a row
const glyph_size = 8;
const font_columns = 16;
const font_width = font_columns * glyph_size;
const font_height = 128 / font_columns * glyph_size;

pub const Rect = struct { x: gl.Int, y: gl.Int, width: gl.Int, height: gl.Int };
pub const Point = struct { x: gl.Int, y: gl.Int };

pub const Recolor = struct { from: [4]f32, to: [4]f32 };

pub const Mirror = struct {
    source: Rect,
    target: Rect,
    // without recolors the mirror is copied as is, with them only matching colors show
    recolors: []const Recolor = &.{},
    tolerance: f32 = 0.01,
};

pub const Image = struct { path: [:0]const u8, target: Rect };

pub const Label = struct {
    text: []const u8,
    target: Point,
    size: gl.Int = 16,
    color: [4]f32 = .{ 1, 1, 1, 1 },
};

const LoadedImage = struct { path: []const u8, texture: gl.Texture };

const Shader = struct {
    program: gl.Uint,
    vertex_array: gl.Uint,
    vertex_buffer: gl.Uint,
    uniform_size: gl.Int,
    uniform_texture: gl.Int,
    uniform_color: gl.Int,
    uniform_recolor_count: gl.Int,
    uniform_recolor_from: gl.Int,
    uniform_recolor_to: gl.Int,
    uniform_tolerance: gl.Int,
};

// x, y, u, v
const Vertex = [4]f32;

var images: std.ArrayList(LoadedImage) = .empty;
var shader: ?Shader = null;
var font: gl.Texture = .{};
var zstbi_ready = false;

pub fn init() void {
    shader = createShader() catch |err| {
        log.err("disabled, {s}", .{@errorName(err)});
        return;
    };
    loadImages();
    font = createFont();
}

// also after reloads, so edited image files show up
pub fn loadImages() void {
    if (shader == null) return;
    for (images.items) |*image| gl.destroy(gl.deleteTextures, &image.texture.id);
    images.clearRetainingCapacity();
    for (config.current.modes) |mode| for (mode.images) |image| {
        if (findImage(image.path) != null) continue;
        // failed loads are kept so they're only logged once
        const texture = loadImage(image.path) orelse gl.Texture{};
        images.append(std.heap.c_allocator, .{ .path = image.path, .texture = texture }) catch {};
    };
}

// capture is what the game drew at the forced resolution
pub fn draw(window_size: Size, capture: ?gl.Texture, mode: *const config.Mode) void {
    const active = shader orelse return;
    gl.viewport(0, 0, window_size.width, window_size.height);
    gl.disable(gl.DEPTH_TEST);
    gl.disable(gl.CULL_FACE);
    gl.disable(gl.STENCIL_TEST);
    gl.useProgram(active.program);
    gl.uniform2f(active.uniform_size, @floatFromInt(window_size.width), @floatFromInt(window_size.height));
    gl.uniform1i(active.uniform_texture, 0);
    gl.uniform4f(active.uniform_color, 1, 1, 1, 1);
    gl.uniform1i(active.uniform_recolor_count, 0);
    gl.blendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
    gl.activeTexture(gl.TEXTURE0);
    gl.bindVertexArray(active.vertex_array);
    gl.bindBuffer(gl.ARRAY_BUFFER, active.vertex_buffer);

    gl.disable(gl.BLEND);
    // the mode's resolution only takes effect at the end of the frame
    if (capture) |texture| if (mode.resolution) |wanted| if (texture.width == wanted.width and texture.height == wanted.height) {
        for (mode.mirrors) |mirror| drawMirror(mirror, texture);
    };

    gl.enable(gl.BLEND);
    for (mode.images) |image| drawImage(image);
    for (mode.labels) |label| drawLabel(label);
}

fn findImage(path: []const u8) ?LoadedImage {
    for (images.items) |image| if (std.mem.eql(u8, image.path, path)) return image;
    return null;
}

fn drawImage(image: Image) void {
    const texture = (findImage(image.path) orelse return).texture;
    if (texture.id == 0) return;
    drawRect(texture, .{ .x = 0, .y = 0, .width = texture.width, .height = texture.height }, image.target);
}

fn drawLabel(label: Label) void {
    const active = shader.?;
    gl.uniform4f(active.uniform_color, label.color[0], label.color[1], label.color[2], label.color[3]);
    defer gl.uniform4f(active.uniform_color, 1, 1, 1, 1);
    gl.bindTexture(gl.TEXTURE_2D, font.id);

    var batch: [64][6]Vertex = undefined;
    var count: usize = 0;
    var x = label.target.x;
    var y = label.target.y;
    for (label.text) |character| {
        if (character == '\n') {
            x = label.target.x;
            y += label.size;
            continue;
        }
        const glyph_index: gl.Int = if (character < 128) character else '?';
        const glyph: Rect = .{
            .x = @mod(glyph_index, font_columns) * glyph_size,
            .y = @divTrunc(glyph_index, font_columns) * glyph_size,
            .width = glyph_size,
            .height = glyph_size,
        };
        const corners = quad(font, glyph, .{ .x = x, .y = y, .width = label.size, .height = label.size });
        // two triangles per glyph, so the whole batch is one draw
        batch[count] = .{ corners[0], corners[1], corners[2], corners[2], corners[1], corners[3] };
        count += 1;
        x += label.size;
        if (count == batch.len) {
            drawGlyphs(batch[0..count]);
            count = 0;
        }
    }
    drawGlyphs(batch[0..count]);
}

fn drawGlyphs(glyphs: []const [6]Vertex) void {
    if (glyphs.len == 0) return;
    gl.bufferData(gl.ARRAY_BUFFER, @intCast(@sizeOf([6]Vertex) * glyphs.len), glyphs.ptr, gl.STREAM_DRAW);
    gl.drawArrays(gl.TRIANGLES, 0, @intCast(6 * glyphs.len));
}

fn drawMirror(mirror: Mirror, capture: gl.Texture) void {
    if (mirror.recolors.len == 0) return drawRect(capture, mirror.source, mirror.target);

    var from: [max_recolors][3]f32 = undefined;
    var to: [max_recolors][4]f32 = undefined;
    for (mirror.recolors, from[0..mirror.recolors.len], to[0..mirror.recolors.len]) |recolor, *from_color, *to_color| {
        from_color.* = recolor.from[0..3].*;
        to_color.* = recolor.to;
    }

    const active = shader.?;
    const count: gl.Int = @intCast(mirror.recolors.len);
    gl.uniform1i(active.uniform_recolor_count, count);
    gl.uniform3fv(active.uniform_recolor_from, count, @ptrCast(&from));
    gl.uniform4fv(active.uniform_recolor_to, count, @ptrCast(&to));
    gl.uniform1f(active.uniform_tolerance, mirror.tolerance);
    // unmatched colors come out transparent
    gl.enable(gl.BLEND);
    drawRect(capture, mirror.source, mirror.target);
    gl.disable(gl.BLEND);
    gl.uniform1i(active.uniform_recolor_count, 0);
}

fn drawRect(texture: gl.Texture, source: Rect, target: Rect) void {
    const corners = quad(texture, source, target);
    gl.bindTexture(gl.TEXTURE_2D, texture.id);
    gl.bufferData(gl.ARRAY_BUFFER, @sizeOf(@TypeOf(corners)), &corners, gl.STREAM_DRAW);
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
}

// corners in triangle strip order, source in texture pixels from the top
fn quad(texture: gl.Texture, source: Rect, target: Rect) [4]Vertex {
    const texture_width: f32 = @floatFromInt(texture.width);
    const texture_height: f32 = @floatFromInt(texture.height);
    const left: f32 = @floatFromInt(target.x);
    const top: f32 = @floatFromInt(target.y);
    const right: f32 = @floatFromInt(target.x + target.width);
    const bottom: f32 = @floatFromInt(target.y + target.height);
    const u_left = @as(f32, @floatFromInt(source.x)) / texture_width;
    const u_right = @as(f32, @floatFromInt(source.x + source.width)) / texture_width;
    const v_top = 1.0 - @as(f32, @floatFromInt(source.y)) / texture_height;
    const v_bottom = 1.0 - @as(f32, @floatFromInt(source.y + source.height)) / texture_height;
    return .{
        .{ left, top, u_left, v_top },
        .{ right, top, u_right, v_top },
        .{ left, bottom, u_left, v_bottom },
        .{ right, bottom, u_right, v_bottom },
    };
}

fn loadImage(path: [:0]const u8) ?gl.Texture {
    if (!zstbi_ready) {
        zstbi.init(std.Io.Threaded.global_single_threaded.io(), std.heap.c_allocator);
        // gl textures start at the bottom row
        zstbi.setFlipVerticallyOnLoad(true);
        zstbi_ready = true;
    }
    var image = zstbi.Image.loadFromFile(path, 4) catch {
        log.err("can't load {s}", .{path});
        return null;
    };
    defer image.deinit();
    // 16 bit images keep the high byte of each channel, in place since the output is never ahead of the input
    if (image.bytes_per_component == 2) {
        const wide: [*]const u16 = @ptrCast(@alignCast(image.data.ptr));
        for (0..image.data.len / 2) |index| image.data[index] = @truncate(wide[index] >> 8);
    }
    return createTexture(@intCast(image.width), @intCast(image.height), image.data.ptr, gl.LINEAR);
}

fn createFont() gl.Texture {
    var pixels: [font_height][font_width][4]u8 = undefined;
    for (font_glyphs, 0..) |glyph, glyph_index| {
        for (glyph, 0..) |row, glyph_y| {
            for (0..glyph_size) |glyph_x| {
                const on = (row >> @intCast(glyph_x)) & 1 == 1;
                const pixel_x = (glyph_index % font_columns) * glyph_size + glyph_x;
                const pixel_y = font_height - 1 - ((glyph_index / font_columns) * glyph_size + glyph_y);
                pixels[pixel_y][pixel_x] = if (on) .{ 255, 255, 255, 255 } else .{ 255, 255, 255, 0 };
            }
        }
    }
    return createTexture(font_width, font_height, &pixels, gl.NEAREST);
}

fn createTexture(width: gl.Int, height: gl.Int, pixels: *const anyopaque, filter: gl.Int) gl.Texture {
    // the game can leave these set, which would skew the upload
    const unpack = [_]gl.Enum{ gl.UNPACK_ROW_LENGTH, gl.UNPACK_SKIP_ROWS, gl.UNPACK_SKIP_PIXELS, gl.UNPACK_ALIGNMENT };
    var saved: [unpack.len]gl.Int = undefined;
    for (unpack, &saved) |name, *value| value.* = gl.getInt(name);
    defer for (unpack, saved) |name, value| gl.pixelStorei(name, value);
    for (unpack) |name| gl.pixelStorei(name, if (name == gl.UNPACK_ALIGNMENT) 4 else 0);

    const saved_texture = gl.getUint(gl.TEXTURE_BINDING_2D);
    defer gl.bindTexture(gl.TEXTURE_2D, saved_texture);

    const id = gl.create(gl.genTextures);
    gl.bindTexture(gl.TEXTURE_2D, id);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, filter);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, filter);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, width, height, 0, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
    return .{ .id = id, .width = width, .height = height };
}

fn createShader() !Shader {
    const core = gl.isCore();
    const program = try gl.compileProgram(
        if (core) core_vertex_shader else legacy_vertex_shader,
        if (core) core_fragment_shader else legacy_fragment_shader,
        &.{ "position", "uv" },
    );

    const saved_vertex_array = gl.getUint(gl.VERTEX_ARRAY_BINDING);
    const saved_vertex_buffer = gl.getUint(gl.ARRAY_BUFFER_BINDING);
    defer {
        gl.bindVertexArray(saved_vertex_array);
        gl.bindBuffer(gl.ARRAY_BUFFER, saved_vertex_buffer);
    }

    const created: Shader = .{
        .program = program,
        .vertex_array = gl.create(gl.genVertexArrays),
        .vertex_buffer = gl.create(gl.genBuffers),
        .uniform_size = gl.getUniformLocation(program, "size"),
        .uniform_texture = gl.getUniformLocation(program, "image"),
        .uniform_color = gl.getUniformLocation(program, "color"),
        .uniform_recolor_count = gl.getUniformLocation(program, "recolor_count"),
        .uniform_recolor_from = gl.getUniformLocation(program, "recolor_from"),
        .uniform_recolor_to = gl.getUniformLocation(program, "recolor_to"),
        .uniform_tolerance = gl.getUniformLocation(program, "tolerance"),
    };
    gl.bindVertexArray(created.vertex_array);
    gl.bindBuffer(gl.ARRAY_BUFFER, created.vertex_buffer);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, 0, @sizeOf(Vertex), null);
    gl.vertexAttribPointer(1, 2, gl.FLOAT, 0, @sizeOf(Vertex), @ptrFromInt(2 * @sizeOf(f32)));
    gl.enableVertexAttribArray(0);
    gl.enableVertexAttribArray(1);
    return created;
}

// legacy is glsl 120, for the compatibility contexts 1.16 and older ask for
const legacy_vertex_shader = @embedFile("shaders/legacy.vert.glsl");
const legacy_fragment_shader = @embedFile("shaders/legacy.frag.glsl");
const core_vertex_shader = @embedFile("shaders/core.vert.glsl");
const core_fragment_shader = @embedFile("shaders/core.frag.glsl");
