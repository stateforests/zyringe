const std = @import("std");
const render = @import("render.zig");
const gl = render.gl;
const input = @import("input.zig");
const lua = @import("lua.zig");
const api = @import("api.zig");
const overlay = render.overlay;
const log = @import("main.zig").log;

pub const Config = struct {
    mirrors: []const overlay.Mirror = &.{},
    images: []const overlay.ImageSpec = &.{},
    texts: []const overlay.Text = &.{},
    keybinds: []const input.keybinds.Keybind = &.{},
    rebinds: []const input.rebinds.Rebind = &.{},
    mouse: Mouse = .{},
};

pub const Mouse = struct { speed: f64 = 1 };

const Error = error{ InvalidConfig, OutOfMemory };

const Parser = struct {
    l: *lua.State,
    gpa: std.mem.Allocator,
    dir: []const u8,
    list_name: []const u8 = "",
    index: usize = 0,
    prefix: []const u8 = "",

    fn fail(p: *Parser, field: []const u8, what: []const u8) Error {
        const dot = if (p.prefix.len > 0 and field.len > 0) "." else "";
        log("config: {s}[{d}].{s}{s}{s}: {s}", .{ p.list_name, p.index + 1, p.prefix, dot, field, what });
        return error.InvalidConfig;
    }

    fn get(p: *Parser, comptime key: [:0]const u8) c_int {
        lua.lua_getfield(p.l, -1, key);
        return lua.lua_type(p.l, -1);
    }

    fn list(p: *Parser, comptime T: type, comptime key: [:0]const u8, comptime item: fn (*Parser) Error!T) Error![]T {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return &.{};
        if (t != lua.LUA_TTABLE) {
            log("config: {s}: expected a list", .{key});
            return error.InvalidConfig;
        }
        const out = try p.gpa.alloc(T, lua.lua_objlen(p.l, -1));
        p.list_name = key;
        for (out, 0..) |*o, i| {
            p.index = i;
            lua.lua_rawgeti(p.l, -1, @intCast(i + 1));
            defer lua.pop(p.l, 1);
            if (lua.lua_type(p.l, -1) != lua.LUA_TTABLE) {
                log("config: {s}[{d}]: expected a table", .{ key, i + 1 });
                return error.InvalidConfig;
            }
            o.* = try item(p);
        }
        return out;
    }

    fn number(p: *Parser, comptime key: [:0]const u8, default: ?f64) Error!f64 {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return default orelse return p.fail(key, "missing");
        if (t != lua.LUA_TNUMBER) return p.fail(key, "expected a number");
        return lua.lua_tonumber(p.l, -1);
    }

    fn int(p: *Parser, comptime key: [:0]const u8, default: ?gl.Int) Error!gl.Int {
        const v = try p.number(key, if (default) |d| @floatFromInt(d) else null);
        if (!(v >= -1e8 and v <= 1e8)) return p.fail(key, "out of range");
        return @intFromFloat(v);
    }

    fn string(p: *Parser, comptime key: [:0]const u8) Error![]const u8 {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t != lua.LUA_TSTRING) return p.fail(key, "expected a string");
        return p.gpa.dupe(u8, lua.toString(p.l, -1));
    }

    fn rect(p: *Parser, comptime key: [:0]const u8) Error!overlay.Rect {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t != lua.LUA_TTABLE) return p.fail(key, "expected a table");
        p.prefix = key;
        defer p.prefix = "";
        return .{
            .x = try p.int("x", null),
            .y = try p.int("y", null),
            .w = try p.int("w", null),
            .h = try p.int("h", null),
        };
    }

    fn color(p: *Parser, comptime key: [:0]const u8, default: ?[4]f32) Error![4]f32 {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return default orelse return p.fail(key, "missing");
        if (t != lua.LUA_TSTRING) return p.fail(key, "expected a color");
        return parseColor(lua.toString(p.l, -1)) orelse return p.fail(key, "expected a color");
    }

    fn size(p: *Parser, comptime key: [:0]const u8) Error![2]gl.Int {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t != lua.LUA_TSTRING) return p.fail(key, "expected a size");
        return parseSize(lua.toString(p.l, -1)) orelse return p.fail(key, "expected a size");
    }

    fn keys(p: *Parser) Error![]const overlay.Key {
        const t = p.get("keys");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return &.{};
        if (t != lua.LUA_TTABLE) return p.fail("keys", "expected a list");
        const n = lua.lua_objlen(p.l, -1);
        if (n > overlay.max_keys) return p.fail("keys", "expected at most 8 keys");
        const out = try p.gpa.alloc(overlay.Key, n);
        p.prefix = "keys";
        defer p.prefix = "";
        for (out, 0..) |*k, i| {
            lua.lua_rawgeti(p.l, -1, @intCast(i + 1));
            defer lua.pop(p.l, 1);
            if (lua.lua_type(p.l, -1) != lua.LUA_TTABLE) return p.fail("", "expected a table");
            k.* = .{ .match = try p.color("match", null), .color = try p.color("color", null) };
        }
        return out;
    }

    fn mirror(p: *Parser) Error!overlay.Mirror {
        const res = try p.size("when");
        return .{
            .from = try p.rect("from"),
            .to = try p.rect("to"),
            .res_w = res[0],
            .res_h = res[1],
            .keys = try p.keys(),
            .tolerance = @floatCast(try p.number("tolerance", 0.01)),
        };
    }

    fn image(p: *Parser) Error!overlay.ImageSpec {
        const raw = try p.string("path");
        return .{ .path = try p.resolvePath(raw), .at = try p.rect("at") };
    }

    fn text(p: *Parser) Error!overlay.Text {
        return .{
            .text = try p.string("text"),
            .x = try p.int("x", null),
            .y = try p.int("y", null),
            .size = try p.int("size", 16),
            .color = try p.color("color", .{ 1, 1, 1, 1 }),
        };
    }

    // sensitivity
    fn mouse(p: *Parser) Error!Mouse {
        const t = p.get("mouse");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return .{};
        if (t != lua.LUA_TTABLE) {
            log("config: mouse: expected a table", .{});
            return error.InvalidConfig;
        }
        const st = p.get("speed");
        defer lua.pop(p.l, 1);
        if (st == lua.LUA_TNIL) return .{};
        const speed = lua.lua_tonumber(p.l, -1);
        if (st != lua.LUA_TNUMBER or !(speed > 0) or !std.math.isFinite(speed)) {
            log("config: mouse.speed: expected a number above 0", .{});
            return error.InvalidConfig;
        }
        return .{ .speed = speed };
    }

    // nyehehehehehehh
    fn keybinds(p: *Parser) Error![]const input.keybinds.Keybind {
        const t = p.get("keybinds");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return &.{};
        if (t != lua.LUA_TTABLE) {
            log("config: keybinds: expected a table", .{});
            return error.InvalidConfig;
        }
        var out: std.ArrayList(input.keybinds.Keybind) = .empty;
        lua.lua_pushnil(p.l);
        while (lua.lua_next(p.l, -2) != 0) {
            if (lua.lua_type(p.l, -2) != lua.LUA_TSTRING) {
                log("config: keybinds: keys must be strings", .{});
                return error.InvalidConfig;
            }
            const name = lua.toString(p.l, -2);
            var kb = input.keybinds.parse(name) orelse {
                log("config: keybinds[\"{s}\"]: unknown key or modifier", .{name});
                return error.InvalidConfig;
            };
            if (lua.lua_type(p.l, -1) != lua.LUA_TFUNCTION) {
                log("config: keybinds[\"{s}\"]: expected a function", .{name});
                return error.InvalidConfig;
            }
            kb.ref = lua.luaL_ref(p.l, lua.LUA_REGISTRYINDEX);
            try out.append(p.gpa, kb);
        }
        return out.toOwnedSlice(p.gpa);
    }

    fn rebinds(p: *Parser) Error![]const input.rebinds.Rebind {
        const t = p.get("rebinds");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return &.{};
        if (t != lua.LUA_TTABLE) {
            log("config: rebinds: expected a table", .{});
            return error.InvalidConfig;
        }
        var out: std.ArrayList(input.rebinds.Rebind) = .empty;
        lua.lua_pushnil(p.l);
        while (lua.lua_next(p.l, -2) != 0) {
            defer lua.pop(p.l, 1);
            if (lua.lua_type(p.l, -2) != lua.LUA_TSTRING) {
                log("config: rebinds: expected string keys", .{});
                return error.InvalidConfig;
            }
            const name = lua.toString(p.l, -2);
            const from = input.bind.fromName(name) orelse {
                log("config: rebinds[\"{s}\"]: unknown key", .{name});
                return error.InvalidConfig;
            };
            if (lua.lua_type(p.l, -1) != lua.LUA_TSTRING) {
                log("config: rebinds[\"{s}\"]: expected a key name", .{name});
                return error.InvalidConfig;
            }
            const to = input.bind.fromName(lua.toString(p.l, -1)) orelse {
                log("config: rebinds[\"{s}\"]: unknown key \"{s}\"", .{ name, lua.toString(p.l, -1) });
                return error.InvalidConfig;
            };
            try out.append(p.gpa, .{ .from = from, .to = to });
        }
        return out.toOwnedSlice(p.gpa);
    }

    fn resolvePath(p: *Parser, raw: []const u8) Error![:0]const u8 {
        if (std.mem.startsWith(u8, raw, "~/")) {
            const home = std.mem.span(std.c.getenv("HOME") orelse return p.fail("path", "can't expand ~ without HOME"));
            return std.fmt.allocPrintSentinel(p.gpa, "{s}/{s}", .{ home, raw[2..] }, 0);
        }
        if (std.mem.startsWith(u8, raw, "/")) return p.gpa.dupeSentinel(u8, raw, 0);
        return std.fmt.allocPrintSentinel(p.gpa, "{s}/{s}", .{ p.dir, raw }, 0);
    }
};

pub var current: Config = .{};
pub var state: ?*lua.State = null;
var arena: ?std.heap.ArenaAllocator = null;

pub fn load() void {
    lua.load() catch |err| {
        log("config disabled: {s}", .{@errorName(err)});
        return;
    };

    var dir_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir = configDir(&dir_buf) orelse {
        log("config disabled: can't find config directory", .{});
        return;
    };
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const path = std.mem.printSentinel(&path_buf, "{s}/config.lua", .{dir}, 0) catch return;

    const l = lua.luaL_newstate() orelse {
        log("config not loaded: out of memory", .{});
        return;
    };
    var next = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    const cfg = parse(next.allocator(), l, dir, path) catch {
        lua.lua_close(l);
        next.deinit();
        log("config not loaded", .{});
        return;
    };
    // keep old config in the event of failure
    if (state) |old| lua.lua_close(old);
    if (arena) |a| a.deinit();
    state = l;
    arena = next;
    current = cfg;
    input.mouse.resetSpeed();
    log("config loaded: {d} mirrors, {d} images, {d} texts, {d} keybinds, {d} rebinds", .{ cfg.mirrors.len, cfg.images.len, cfg.texts.len, cfg.keybinds.len, cfg.rebinds.len });
}

fn configDir(buf: []u8) ?[]const u8 {
    if (std.c.getenv("XDG_CONFIG_HOME")) |xdg| {
        return std.fmt.bufPrint(buf, "{s}/zyringe", .{std.mem.span(xdg)}) catch null;
    }
    const home = std.c.getenv("HOME") orelse return null;
    return std.fmt.bufPrint(buf, "{s}/.config/zyringe", .{std.mem.span(home)}) catch null;
}

fn parse(gpa: std.mem.Allocator, l: *lua.State, dir: []const u8, path: [:0]const u8) Error!Config {
    lua.luaL_openlibs(l);
    lua.addSearchPath(l, dir);
    api.register(l);

    if (lua.luaL_loadfile(l, path) != 0) {
        log("config: {s}", .{lua.toString(l, -1)});
        return error.InvalidConfig;
    }
    if (!lua.call(l, 0, 1)) return error.InvalidConfig;
    defer lua.pop(l, 1);
    if (lua.lua_type(l, -1) != lua.LUA_TTABLE) {
        log("config: config.lua must return a table", .{});
        return error.InvalidConfig;
    }

    var p: Parser = .{ .l = l, .gpa = gpa, .dir = dir };
    return .{
        .mirrors = try p.list(overlay.Mirror, "mirrors", Parser.mirror),
        .images = try p.list(overlay.ImageSpec, "images", Parser.image),
        .texts = try p.list(overlay.Text, "texts", Parser.text),
        .keybinds = try p.keybinds(),
        .rebinds = try p.rebinds(),
        .mouse = try p.mouse(),
    };
}

fn parseColor(s: []const u8) ?[4]f32 {
    if (s.len != 7 and s.len != 9) return null;
    if (s[0] != '#') return null;
    const v = std.fmt.parseInt(u32, s[1..], 16) catch return null;
    const rgba = if (s.len == 7) v << 8 | 0xff else v;
    var out: [4]f32 = undefined;
    for (&out, 0..) |*c, i| c.* = @as(f32, @floatFromInt(rgba >> @intCast(24 - 8 * i) & 0xff)) / 255;
    return out;
}

fn parseSize(s: []const u8) ?[2]gl.Int {
    const x = std.mem.indexOfScalar(u8, s, 'x') orelse return null;
    const w = std.fmt.parseInt(gl.Int, s[0..x], 10) catch return null;
    const h = std.fmt.parseInt(gl.Int, s[x + 1 ..], 10) catch return null;
    if (w <= 0 or h <= 0) return null;
    return .{ w, h };
}
