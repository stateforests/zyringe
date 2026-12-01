const std = @import("std");
const builtin = @import("builtin");

const RTLD_NEXT: ?*anyopaque = @ptrFromInt(std.math.maxInt(usize));
const RTLD_DEEPBIND: c_int = 0x8;
const PRESS = 1;
const KEY_F1 = 290;

const DlsymFn = *const fn (?*anyopaque, [*:0]const u8) callconv(.c) ?*anyopaque;
const DlopenFn = *const fn (?[*:0]const u8, c_int) callconv(.c) ?*anyopaque;
const SwapFn = *const fn (?*anyopaque) callconv(.c) void;
const SizeFn = *const fn (?*anyopaque, ?*c_int, ?*c_int) callconv(.c) void;

const gl = struct {
    pub const Enum = c_uint;
    pub const Int = c_int;
    pub const Uint = c_uint;

    pub const GetProcFn = *const fn ([*:0]const u8) callconv(.c) ?*anyopaque;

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
    pub const STATIC_DRAW = 0x88E4;
    pub const VERTEX_ARRAY_BINDING = 0x85B5;
    pub const DRAW_FRAMEBUFFER = 0x8CA9;
    pub const DRAW_FRAMEBUFFER_BINDING = 0x8CA6;
    pub const CONTEXT_PROFILE_MASK = 0x9126;
    pub const FRAGMENT_SHADER = 0x8B30;
    pub const VERTEX_SHADER = 0x8B31;
    pub const COMPILE_STATUS = 0x8B81;
    pub const LINK_STATUS = 0x8B82;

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
    pub var uniform2f: *const fn (Int, f32, f32) callconv(.c) void = undefined;
    pub var uniform4f: *const fn (Int, f32, f32, f32, f32) callconv(.c) void = undefined;
    pub var genBuffers: *const fn (Int, [*]Uint) callconv(.c) void = undefined;
    pub var bindBuffer: *const fn (Enum, Uint) callconv(.c) void = undefined;
    pub var bufferData: *const fn (Enum, isize, ?*const anyopaque, Enum) callconv(.c) void = undefined;
    pub var genVertexArrays: *const fn (Int, [*]Uint) callconv(.c) void = undefined;
    pub var bindVertexArray: *const fn (Uint) callconv(.c) void = undefined;
    pub var vertexAttribPointer: *const fn (Uint, Int, Enum, u8, Int, ?*const anyopaque) callconv(.c) void = undefined;
    pub var enableVertexAttribArray: *const fn (Uint) callconv(.c) void = undefined;
    pub var drawArrays: *const fn (Enum, Int, Int) callconv(.c) void = undefined;
    pub var bindFramebuffer: *const fn (Enum, Uint) callconv(.c) void = undefined;

    fn isFnPtr(comptime T: type) bool {
        const info = @typeInfo(T);
        return info == .pointer and @typeInfo(info.pointer.child) == .@"fn";
    }

    pub fn load(gp: GetProcFn) error{MissingFunction}!void {
        const self = @This();
        inline for (@typeInfo(self).@"struct".decl_names) |name| {
            if (comptime isFnPtr(@TypeOf(@field(self, name)))) {
                const sym = comptime "gl" ++ [_]u8{std.ascii.toUpper(name[0])} ++ name[1..];
                const p = gp(sym) orelse {
                    log("missing {s}", .{sym});
                    return error.MissingFunction;
                };
                @field(self, name) = @ptrCast(@alignCast(p));
            }
        }
    }

    pub fn isCore() bool {
        const ver = std.mem.span(getString(VERSION) orelse return false);
        log("GL {s}", .{ver});
        if (ver.len < 3 or ver[0] < '3' or (ver[0] == '3' and ver[2] < '2')) return false;
        const mask = getInt(CONTEXT_PROFILE_MASK);
        _ = getError();
        return mask & 1 != 0;
    }

    pub fn getInt(pname: Enum) Int {
        var v: Int = 0;
        getIntegerv(pname, @ptrCast(&v));
        return v;
    }

    pub fn getUint(pname: Enum) Uint {
        return @intCast(getInt(pname));
    }

    pub fn enabled(cap: Enum) bool {
        return isEnabled(cap) != 0;
    }

    pub fn setEnabled(cap: Enum, on: bool) void {
        if (on) enable(cap) else disable(cap);
    }

    pub fn create(gen: *const fn (Int, [*]Uint) callconv(.c) void) Uint {
        var id: Uint = 0;
        gen(1, @ptrCast(&id));
        return id;
    }
};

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

const InitState = enum { pending, ready, failed };
const KeyCb = *const fn (?*anyopaque, c_int, c_int, c_int, c_int) callconv(.c) void;
const SetKeyCbFn = *const fn (?*anyopaque, ?KeyCb) callconv(.c) ?KeyCb;

extern "c" fn dlvsym(handle: ?*anyopaque, name: [*:0]const u8, version: [*:0]const u8) ?*anyopaque;

var real_dlsym: ?DlsymFn = null;
var real_swap: ?SwapFn = null;
var real_get_proc: ?gl.GetProcFn = null;
var real_get_fb_size: ?SizeFn = null;
var real_set_key_cb: ?SetKeyCbFn = null;

var game_key_cb: ?KeyCb = null;

var program: gl.Uint = 0;
var quad_vao: gl.Uint = 0;
var u_size: gl.Int = -1;
var u_color: gl.Int = -1;
var init_state: InitState = .pending;
var show_quad = true;

const hooks = .{
    .{ "glfwSwapBuffers", &real_swap, &swapBuffers },
    .{ "glfwGetProcAddress", &real_get_proc, null },
    .{ "glfwGetFramebufferSize", &real_get_fb_size, null },
    .{ "glfwSetKeyCallback", &real_set_key_cb, &setKeyCallback },
};

fn log(comptime fmt: []const u8, args: anytype) void {
    var buf: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(buf[0 .. buf.len - 1]);
    w.print("zyringe: " ++ fmt, args) catch {};
    buf[w.end] = '\n';
    _ = std.c.write(2, &buf, w.end + 1);
}

fn init() callconv(.c) void {
    log("hello", .{});
}

// runs before glfw exists (they are no contact heh)
export const zyringe_init linksection(".init_array") = &init;

fn intercept(comptime table: anytype, name: []const u8, ptr: *anyopaque) ?*anyopaque {
    inline for (table) |h| {
        if (std.mem.eql(u8, name, h[0])) {
            const Slot = @typeInfo(@TypeOf(h[1])).pointer.child;
            @atomicStore(Slot, h[1], @ptrCast(@alignCast(ptr)), .release);
            return if (comptime @TypeOf(h[2]) == @TypeOf(null)) ptr else @ptrCast(@constCast(h[2]));
        }
    }
    return null;
}

// get real dlsym through version cuz it was replaced
fn getRealDlsym() ?DlsymFn {
    if (@atomicLoad(?DlsymFn, &real_dlsym, .acquire)) |f| return f;
    const fallback = if (builtin.cpu.arch == .aarch64) "GLIBC_2.17" else "GLIBC_2.2.5";
    for ([_][*:0]const u8{ "GLIBC_2.34", fallback }) |version| {
        const p = dlvsym(RTLD_NEXT, "dlsym", version) orelse continue;
        const f: DlsymFn = @ptrCast(@alignCast(p));
        @atomicStore(?DlsymFn, &real_dlsym, f, .release);
        return f;
    }
    return null;
}

export fn dlsym(handle: ?*anyopaque, name: [*:0]const u8) callconv(.c) ?*anyopaque {
    const rd = getRealDlsym() orelse return null;
    const ptr = rd(handle, name) orelse return null;
    return intercept(hooks, std.mem.span(name), ptr) orelse ptr;
}

export fn dlopen(path: ?[*:0]const u8, flags: c_int) callconv(.c) ?*anyopaque {
    const rd = getRealDlsym() orelse return null;
    const real: DlopenFn = @ptrCast(@alignCast(rd(RTLD_NEXT, "dlopen") orelse return null));
    // deepbind would allow libraries to skip hooks
    return real(path, flags & ~RTLD_DEEPBIND);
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

fn setupGl(gp: gl.GetProcFn) !void {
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

fn drawQuad(w: gl.Int, h: gl.Int) void {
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

fn initRender() void {
    const gp = real_get_proc orelse {
        init_state = .failed;
        return;
    };
    setupGl(gp) catch |err| {
        log("render init failed: {s}", .{@errorName(err)});
        init_state = .failed;
        return;
    };
    init_state = .ready;
    log("render ready", .{});
}

fn swapBuffers(win: ?*anyopaque) callconv(.c) void {
    if (init_state == .pending) initRender();
    if (init_state == .ready and show_quad) {
        var w: c_int = 0;
        var h: c_int = 0;
        if (real_get_fb_size) |f| f(win, &w, &h);
        drawQuad(w, h);
    }
    if (@atomicLoad(?SwapFn, &real_swap, .acquire)) |swap| swap(win);
}

fn setKeyCallback(win: ?*anyopaque, cb: ?KeyCb) callconv(.c) ?KeyCb {
    const prev = game_key_cb;
    game_key_cb = cb;
    if (real_set_key_cb) |f| _ = f(win, if (cb != null) &keyCallback else null);
    return prev;
}

fn keyCallback(win: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, mods: c_int) callconv(.c) void {
    if (key == KEY_F1) {
        if (action == PRESS) show_quad = !show_quad;
        return;
    }
    if (game_key_cb) |cb| cb(win, key, scancode, action, mods);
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
