const std = @import("std");
const log = std.log.scoped(.render);

pub const Enum = c_uint;
pub const Int = c_int;
pub const Uint = c_uint;
pub const TRIANGLES = 0x0004;
pub const TRIANGLE_STRIP = 0x0005;
pub const FLOAT = 0x1406;
pub const VERSION = 0x1F02;
pub const BLEND = 0x0BE2;
pub const DEPTH_TEST = 0x0B71;
pub const CULL_FACE = 0x0B44;
pub const SCISSOR_TEST = 0x0C11;
pub const STENCIL_TEST = 0x0B90;
pub const SRC_ALPHA = 0x0302;
pub const ONE_MINUS_SRC_ALPHA = 0x0303;
pub const ONE = 1;
pub const BLEND_SRC_RGB = 0x80C9;
pub const BLEND_DST_RGB = 0x80C8;
pub const BLEND_SRC_ALPHA = 0x80CB;
pub const BLEND_DST_ALPHA = 0x80CA;
pub const VIEWPORT = 0x0BA2;
pub const CURRENT_PROGRAM = 0x8B8D;
pub const ARRAY_BUFFER = 0x8892;
pub const ARRAY_BUFFER_BINDING = 0x8894;
pub const STREAM_DRAW = 0x88E0;
pub const TEXTURE0 = 0x84C0;
pub const ACTIVE_TEXTURE = 0x84E0;
pub const VERTEX_ARRAY_BINDING = 0x85B5;
pub const DRAW_FRAMEBUFFER = 0x8CA9;
pub const DRAW_FRAMEBUFFER_BINDING = 0x8CA6;
pub const CONTEXT_PROFILE_MASK = 0x9126;
pub const FRAGMENT_SHADER = 0x8B30;
pub const VERTEX_SHADER = 0x8B31;
pub const COMPILE_STATUS = 0x8B81;
pub const LINK_STATUS = 0x8B82;
pub const COLOR_BUFFER_BIT = 0x4000;
pub const NEAREST = 0x2600;
pub const LINEAR = 0x2601;
pub const UNPACK_ROW_LENGTH = 0x0CF2;
pub const UNPACK_SKIP_ROWS = 0x0CF3;
pub const UNPACK_SKIP_PIXELS = 0x0CF4;
pub const UNPACK_ALIGNMENT = 0x0CF5;
pub const TEXTURE_2D = 0x0DE1;
pub const TEXTURE_BINDING_2D = 0x8069;
pub const TEXTURE_MIN_FILTER = 0x2801;
pub const TEXTURE_MAG_FILTER = 0x2800;
pub const RGBA = 0x1908;
pub const RGBA8 = 0x8058;
pub const UNSIGNED_BYTE = 0x1401;
pub const MAX_TEXTURE_SIZE = 0x0D33;
pub const MAX_RENDERBUFFER_SIZE = 0x84E8;
pub const FRAMEBUFFER = 0x8D40;
pub const READ_FRAMEBUFFER = 0x8CA8;
pub const READ_FRAMEBUFFER_BINDING = 0x8CAA;
pub const FRAMEBUFFER_COMPLETE = 0x8CD5;
pub const COLOR_ATTACHMENT0 = 0x8CE0;
pub const DEPTH_STENCIL_ATTACHMENT = 0x821A;
pub const RENDERBUFFER = 0x8D41;
pub const RENDERBUFFER_BINDING = 0x8CA7;
pub const DEPTH24_STENCIL8 = 0x88F0;
pub const COLOR_CLEAR_VALUE = 0x0C22;
pub const COLOR_WRITEMASK = 0x0C23;

pub const GetProcFn = *const fn ([*:0]const u8) callconv(.c) ?*anyopaque;

// id is 0 when there is none
pub const Texture = struct { id: Uint = 0, width: Int = 0, height: Int = 0 };

// named without their gl prefix and filled in by load

pub var getError: *const fn () callconv(.c) Enum = undefined;
pub var getString: *const fn (Enum) callconv(.c) ?[*:0]const u8 = undefined;
pub var getIntegerv: *const fn (Enum, [*]Int) callconv(.c) void = undefined;
pub var isEnabled: *const fn (Enum) callconv(.c) u8 = undefined;
pub var enable: *const fn (Enum) callconv(.c) void = undefined;
pub var disable: *const fn (Enum) callconv(.c) void = undefined;
pub var blendFuncSeparate: *const fn (Enum, Enum, Enum, Enum) callconv(.c) void = undefined;
pub var viewport: *const fn (Int, Int, Int, Int) callconv(.c) void = undefined;
pub var createShader: *const fn (Enum) callconv(.c) Uint = undefined;
pub var shaderSource: *const fn (Uint, Int, [*]const [*:0]const u8, ?[*]const Int) callconv(.c) void = undefined;
pub var compileShader: *const fn (Uint) callconv(.c) void = undefined;
pub var getShaderiv: *const fn (Uint, Enum, *Int) callconv(.c) void = undefined;
pub var getShaderInfoLog: *const fn (Uint, Int, ?*Int, [*]u8) callconv(.c) void = undefined;
pub var deleteShader: *const fn (Uint) callconv(.c) void = undefined;
pub var createProgram: *const fn () callconv(.c) Uint = undefined;
pub var attachShader: *const fn (Uint, Uint) callconv(.c) void = undefined;
pub var bindAttribLocation: *const fn (Uint, Uint, [*:0]const u8) callconv(.c) void = undefined;
pub var linkProgram: *const fn (Uint) callconv(.c) void = undefined;
pub var getProgramiv: *const fn (Uint, Enum, *Int) callconv(.c) void = undefined;
pub var getProgramInfoLog: *const fn (Uint, Int, ?*Int, [*]u8) callconv(.c) void = undefined;
pub var useProgram: *const fn (Uint) callconv(.c) void = undefined;
pub var getUniformLocation: *const fn (Uint, [*:0]const u8) callconv(.c) Int = undefined;
pub var uniform1i: *const fn (Int, Int) callconv(.c) void = undefined;
pub var uniform2f: *const fn (Int, f32, f32) callconv(.c) void = undefined;
pub var uniform1f: *const fn (Int, f32) callconv(.c) void = undefined;
pub var uniform4f: *const fn (Int, f32, f32, f32, f32) callconv(.c) void = undefined;
pub var uniform3fv: *const fn (Int, Int, [*]const f32) callconv(.c) void = undefined;
pub var uniform4fv: *const fn (Int, Int, [*]const f32) callconv(.c) void = undefined;
pub var genBuffers: *const fn (Int, [*]Uint) callconv(.c) void = undefined;
pub var bindBuffer: *const fn (Enum, Uint) callconv(.c) void = undefined;
pub var bufferData: *const fn (Enum, isize, ?*const anyopaque, Enum) callconv(.c) void = undefined;
pub var genVertexArrays: *const fn (Int, [*]Uint) callconv(.c) void = undefined;
pub var bindVertexArray: *const fn (Uint) callconv(.c) void = undefined;
pub var vertexAttribPointer: *const fn (Uint, Int, Enum, u8, Int, ?*const anyopaque) callconv(.c) void = undefined;
pub var enableVertexAttribArray: *const fn (Uint) callconv(.c) void = undefined;
pub var drawArrays: *const fn (Enum, Int, Int) callconv(.c) void = undefined;
pub var bindFramebuffer: *const fn (Enum, Uint) callconv(.c) void = undefined;
pub var genFramebuffers: *const fn (Int, [*]Uint) callconv(.c) void = undefined;
pub var deleteFramebuffers: *const fn (Int, [*]const Uint) callconv(.c) void = undefined;
pub var framebufferTexture2D: *const fn (Enum, Enum, Enum, Uint, Int) callconv(.c) void = undefined;
pub var framebufferRenderbuffer: *const fn (Enum, Enum, Enum, Uint) callconv(.c) void = undefined;
pub var checkFramebufferStatus: *const fn (Enum) callconv(.c) Enum = undefined;
pub var blitFramebuffer: *const fn (Int, Int, Int, Int, Int, Int, Int, Int, Enum, Enum) callconv(.c) void = undefined;
pub var genRenderbuffers: *const fn (Int, [*]Uint) callconv(.c) void = undefined;
pub var deleteRenderbuffers: *const fn (Int, [*]const Uint) callconv(.c) void = undefined;
pub var bindRenderbuffer: *const fn (Enum, Uint) callconv(.c) void = undefined;
pub var renderbufferStorage: *const fn (Enum, Enum, Int, Int) callconv(.c) void = undefined;
pub var genTextures: *const fn (Int, [*]Uint) callconv(.c) void = undefined;
pub var deleteTextures: *const fn (Int, [*]const Uint) callconv(.c) void = undefined;
pub var activeTexture: *const fn (Enum) callconv(.c) void = undefined;
pub var bindTexture: *const fn (Enum, Uint) callconv(.c) void = undefined;
pub var texImage2D: *const fn (Enum, Int, Int, Int, Int, Int, Enum, Enum, ?*const anyopaque) callconv(.c) void = undefined;
pub var pixelStorei: *const fn (Enum, Int) callconv(.c) void = undefined;
pub var texParameteri: *const fn (Enum, Enum, Int) callconv(.c) void = undefined;
pub var clear: *const fn (Enum) callconv(.c) void = undefined;
pub var clearColor: *const fn (f32, f32, f32, f32) callconv(.c) void = undefined;
pub var colorMask: *const fn (u8, u8, u8, u8) callconv(.c) void = undefined;
pub var getFloatv: *const fn (Enum, [*]f32) callconv(.c) void = undefined;
pub var getBooleanv: *const fn (Enum, [*]u8) callconv(.c) void = undefined;

// fills every function pointer above with gl ++ its name
pub fn load(get_proc_address: GetProcFn) error{MissingFunction}!void {
    const self = @This();
    inline for (@typeInfo(self).@"struct".decl_names) |name| {
        if (comptime @import("../hooks.zig").isFunctionPointer(@TypeOf(@field(self, name)))) {
            const symbol_name = comptime "gl" ++ [_]u8{std.ascii.toUpper(name[0])} ++ name[1..];
            const symbol = get_proc_address(symbol_name) orelse {
                log.err("missing {s}", .{symbol_name});
                return error.MissingFunction;
            };
            @field(self, name) = @ptrCast(@alignCast(symbol));
        }
    }
}

// core contexts need the newer shaders
pub fn isCore() bool {
    const version = std.mem.span(getString(VERSION) orelse return false);
    log.info("gl {s}", .{version});
    if (version.len < 3 or version[0] < '3' or (version[0] == '3' and version[2] < '2')) return false;
    const mask = getInt(CONTEXT_PROFILE_MASK);
    // older contexts error on the query
    _ = getError();
    return mask & 1 != 0;
}

pub fn getInt(name: Enum) Int {
    var value: Int = 0;
    getIntegerv(name, @ptrCast(&value));
    return value;
}

pub fn getUint(name: Enum) Uint {
    return @intCast(getInt(name));
}

pub fn enabled(capability: Enum) bool {
    return isEnabled(capability) != 0;
}

pub fn setEnabled(capability: Enum, on: bool) void {
    if (on) enable(capability) else disable(capability);
}

pub fn create(generate: *const fn (Int, [*]Uint) callconv(.c) void) Uint {
    var id: Uint = 0;
    generate(1, @ptrCast(&id));
    return id;
}

pub fn destroy(delete: *const fn (Int, [*]const Uint) callconv(.c) void, id: *Uint) void {
    if (id.* != 0) delete(1, @ptrCast(id));
    id.* = 0;
}

// attributes are bound to locations in order
pub fn compileProgram(vertex_source: [*:0]const u8, fragment_source: [*:0]const u8, attributes: []const [*:0]const u8) !Uint {
    const vertex_shader = try buildShader(VERTEX_SHADER, vertex_source);
    defer deleteShader(vertex_shader);
    const fragment_shader = try buildShader(FRAGMENT_SHADER, fragment_source);
    defer deleteShader(fragment_shader);

    const program = createProgram();
    attachShader(program, vertex_shader);
    attachShader(program, fragment_shader);
    for (attributes, 0..) |name, index| bindAttribLocation(program, @intCast(index), name);
    linkProgram(program);
    var status: Int = 0;
    getProgramiv(program, LINK_STATUS, &status);
    if (status != 0) return program;

    var buffer: [512]u8 = undefined;
    var length: Int = 0;
    getProgramInfoLog(program, buffer.len, &length, &buffer);
    log.err("shader link failed, {s}", .{buffer[0..@intCast(length)]});
    return error.ProgramLink;
}

fn buildShader(kind: Enum, source: [*:0]const u8) !Uint {
    const shader = createShader(kind);
    shaderSource(shader, 1, @ptrCast(&source), null);
    compileShader(shader);
    var status: Int = 0;
    getShaderiv(shader, COMPILE_STATUS, &status);
    if (status != 0) return shader;

    var buffer: [512]u8 = undefined;
    var length: Int = 0;
    getShaderInfoLog(shader, buffer.len, &length, &buffer);
    log.err("shader compile failed, {s}", .{buffer[0..@intCast(length)]});
    deleteShader(shader);
    return error.ShaderCompile;
}
