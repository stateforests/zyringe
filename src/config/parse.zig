const std = @import("std");
const config = @import("../config.zig");
const lua = @import("../lua.zig");
const input = @import("../input.zig");
const render = @import("../render.zig");
const overlay = render.overlay;
const log = @import("../main.zig").log;

const Size = render.window.Size;
const Mirror = overlay.Mirror;
const Image = overlay.Image;
const Label = overlay.Label;
const Keybind = input.keybinds.Keybind;
const Rebind = input.rebinds.Rebind;

pub const Error = error{ InvalidConfig, OutOfMemory };

const max_size = 16384;

fn Named(comptime T: type) type {
    return struct { name: []const u8, value: T };
}

// mirrors, images and labels are defined once by name, then picked by modes
const Definitions = struct {
    mirrors: []const Named(Mirror),
    images: []const Named(Image),
    labels: []const Named(Label),
};

// reads the table config.lua returns
pub fn root(gpa: std.mem.Allocator, l: *lua.State, dir: []const u8) Error!config.Config {
    var p: Parser = .{ .l = l, .gpa = gpa, .dir = dir };
    const defs: Definitions = .{
        .mirrors = try p.definitions(Mirror, "mirrors", Parser.mirror),
        .images = try p.definitions(Image, "images", Parser.image),
        .labels = try p.definitions(Label, "labels", Parser.label),
    };
    const in = try p.inputs();
    return .{
        .mouse = in.mouse,
        .keys = in.keys,
        .modes = try p.modes(defs),
        .keybinds = try p.keybinds(),
        .rebinds = try p.rebinds(),
    };
}

// every read is from the table on top of the lua stack
const Parser = struct {
    l: *lua.State,
    gpa: std.mem.Allocator,
    dir: []const u8,
    // where errors happened, e.g. modes.tall.mirrors[2]
    path_buf: [256]u8 = undefined,
    path_len: usize = 0,

    fn enter(p: *Parser, comptime fmt: []const u8, args: anytype) usize {
        const old = p.path_len;
        var n: usize = 0;
        if (old > 0 and fmt[0] != '[' and old < p.path_buf.len) {
            p.path_buf[old] = '.';
            n = 1;
        }
        const s = std.fmt.bufPrint(p.path_buf[old + n ..], fmt, args) catch "";
        p.path_len = old + n + s.len;
        return old;
    }

    fn leave(p: *Parser, old: usize) void {
        p.path_len = old;
    }

    fn fail(p: *Parser, field: []const u8, what: []const u8) Error {
        const path = p.path_buf[0..p.path_len];
        const dot = if (path.len > 0 and field.len > 0) "." else "";
        log("config: {s}{s}{s}: {s}", .{ path, dot, field, what });
        return error.InvalidConfig;
    }

    fn get(p: *Parser, comptime key: [:0]const u8) c_int {
        lua.lua_getfield(p.l, -1, key);
        return lua.lua_type(p.l, -1);
    }

    // { name = { ... }, ... }
    fn definitions(p: *Parser, comptime T: type, comptime key: [:0]const u8, comptime item: fn (*Parser, ?T) Error!T) Error![]const Named(T) {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return &.{};
        if (t != lua.LUA_TTABLE) return p.fail(key, "expected a table");
        var out: std.ArrayList(Named(T)) = .empty;
        lua.lua_pushnil(p.l);
        while (lua.lua_next(p.l, -2) != 0) {
            defer lua.pop(p.l, 1);
            if (lua.lua_type(p.l, -2) != lua.LUA_TSTRING) return p.fail(key, "expected names as keys");
            const name = try p.gpa.dupe(u8, lua.toString(p.l, -2));
            const old = p.enter("{s}.{s}", .{ key, name });
            defer p.leave(old);
            if (lua.lua_type(p.l, -1) != lua.LUA_TTABLE) return p.fail("", "expected a table");
            try out.append(p.gpa, .{ .name = name, .value = try item(p, null) });
        }
        return out.toOwnedSlice(p.gpa);
    }

    // { "eye", { "pie", target = { ... } } }, in draw order
    fn picks(p: *Parser, comptime T: type, comptime key: [:0]const u8, comptime noun: []const u8, defs: []const Named(T), comptime item: fn (*Parser, ?T) Error!T) Error![]const T {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return &.{};
        if (t != lua.LUA_TTABLE) return p.fail(key, "expected a list");
        const out = try p.gpa.alloc(T, lua.lua_objlen(p.l, -1));
        const old = p.enter("{s}", .{key});
        defer p.leave(old);
        for (out, 0..) |*o, i| {
            lua.lua_rawgeti(p.l, -1, @intCast(i + 1));
            defer lua.pop(p.l, 1);
            const old_item = p.enter("[{d}]", .{i + 1});
            defer p.leave(old_item);
            switch (lua.lua_type(p.l, -1)) {
                lua.LUA_TSTRING => o.* = try p.lookup(T, noun, defs, lua.toString(p.l, -1)),
                lua.LUA_TTABLE => {
                    lua.lua_rawgeti(p.l, -1, 1);
                    const named = lua.lua_type(p.l, -1) == lua.LUA_TSTRING;
                    const base = if (named) p.lookup(T, noun, defs, lua.toString(p.l, -1)) else error.InvalidConfig;
                    lua.pop(p.l, 1);
                    if (!named) return p.fail("", "expected the " ++ noun ++ " name first");
                    // fields given here replace the definition's
                    o.* = try item(p, try base);
                },
                else => return p.fail("", "expected a " ++ noun ++ " name"),
            }
        }
        return out;
    }

    fn lookup(p: *Parser, comptime T: type, comptime noun: []const u8, defs: []const Named(T), name: []const u8) Error!T {
        for (defs) |d| if (std.mem.eql(u8, d.name, name)) return d.value;
        log("config: {s}: unknown {s} \"{s}\"", .{ p.path_buf[0..p.path_len], noun, name });
        return error.InvalidConfig;
    }

    fn modes(p: *Parser, defs: Definitions) Error![]const config.Mode {
        var out: std.ArrayList(config.Mode) = .empty;
        const t = p.get("modes");
        defer lua.pop(p.l, 1);
        if (t != lua.LUA_TNIL and t != lua.LUA_TTABLE) return p.fail("modes", "expected a table");
        if (t == lua.LUA_TTABLE) {
            lua.lua_pushnil(p.l);
            while (lua.lua_next(p.l, -2) != 0) {
                defer lua.pop(p.l, 1);
                if (lua.lua_type(p.l, -2) != lua.LUA_TSTRING) return p.fail("modes", "expected names as keys");
                const name = try p.gpa.dupe(u8, lua.toString(p.l, -2));
                const old = p.enter("modes.{s}", .{name});
                defer p.leave(old);
                if (lua.lua_type(p.l, -1) != lua.LUA_TTABLE) return p.fail("", "expected a table");
                try out.append(p.gpa, try p.mode(name, defs));
            }
        }
        for (out.items) |m| if (std.mem.eql(u8, m.name, "normal")) return out.toOwnedSlice(p.gpa);
        try out.append(p.gpa, .{ .name = "normal" });
        return out.toOwnedSlice(p.gpa);
    }

    fn mode(p: *Parser, name: []const u8, defs: Definitions) Error!config.Mode {
        const m: config.Mode = .{
            .name = name,
            .resolution = try p.size("resolution"),
            .mouse_speed = try p.speed(),
            .mirrors = try p.picks(Mirror, "mirrors", "mirror", defs.mirrors, mirror),
            .images = try p.picks(Image, "images", "image", defs.images, image),
            .labels = try p.picks(Label, "labels", "label", defs.labels, label),
        };
        if (m.resolution != null and std.mem.eql(u8, name, "normal")) return p.fail("resolution", "normal uses the window size");
        // mirrors copy from the forced resolution
        if (m.resolution == null and m.mirrors.len > 0) return p.fail("mirrors", "mirrors need a resolution");
        return m;
    }

    fn mirror(p: *Parser, base: ?Mirror) Error!Mirror {
        return .{
            .source = try p.rect("source", if (base) |b| b.source else null),
            .target = try p.rect("target", if (base) |b| b.target else null),
            .recolor = try p.recolors(if (base) |b| b.recolor else &.{}),
            .tolerance = @floatCast(try p.number("tolerance", if (base) |b| b.tolerance else 0.01)),
        };
    }

    fn image(p: *Parser, base: ?Image) Error!Image {
        return .{
            .path = try p.imagePath(if (base) |b| b.path else null),
            .target = try p.rect("target", if (base) |b| b.target else null),
        };
    }

    fn label(p: *Parser, base: ?Label) Error!Label {
        return .{
            .text = try p.string("text", if (base) |b| b.text else null),
            .target = try p.point("target", if (base) |b| b.target else null),
            .size = try p.int("size", if (base) |b| b.size else 16),
            .color = try p.color("color", if (base) |b| b.color else .{ 1, 1, 1, 1 }),
        };
    }

    fn inputs(p: *Parser) Error!struct { mouse: config.Mouse, keys: config.Keys } {
        const t = p.get("input");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return .{ .mouse = .{}, .keys = .{} };
        if (t != lua.LUA_TTABLE) return p.fail("input", "expected a table");
        const old = p.enter("input", .{});
        defer p.leave(old);
        return .{ .mouse = .{ .speed = (try p.speed()) orelse 1 }, .keys = try p.keys() };
    }

    // sensitivity
    fn speed(p: *Parser) Error!?f64 {
        const t = p.get("mouse");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return null;
        if (t != lua.LUA_TTABLE) return p.fail("mouse", "expected a table");
        const old = p.enter("mouse", .{});
        defer p.leave(old);
        return p.positive("speed");
    }

    fn keys(p: *Parser) Error!config.Keys {
        const t = p.get("keys");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return .{};
        if (t != lua.LUA_TTABLE) return p.fail("keys", "expected a table");
        const old = p.enter("keys", .{});
        defer p.leave(old);
        const k: config.Keys = .{
            .repeat_rate = try p.positive("repeat_rate"),
            .repeat_delay = try p.positive("repeat_delay"),
            .layout = try p.cString("layout"),
        };
        if ((k.repeat_rate == null) != (k.repeat_delay == null)) return p.fail("", "repeat_rate and repeat_delay go together");
        return k;
    }

    fn recolors(p: *Parser, base: []const overlay.Recolor) Error![]const overlay.Recolor {
        const t = p.get("recolor");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return base;
        if (t != lua.LUA_TTABLE) return p.fail("recolor", "expected a list");
        const n = lua.lua_objlen(p.l, -1);
        if (n > overlay.max_recolors) return p.fail("recolor", "expected at most 8 colors");
        const out = try p.gpa.alloc(overlay.Recolor, n);
        const old = p.enter("recolor", .{});
        defer p.leave(old);
        for (out, 0..) |*r, i| {
            lua.lua_rawgeti(p.l, -1, @intCast(i + 1));
            defer lua.pop(p.l, 1);
            const old_item = p.enter("[{d}]", .{i + 1});
            defer p.leave(old_item);
            if (lua.lua_type(p.l, -1) != lua.LUA_TTABLE) return p.fail("", "expected a table");
            r.* = .{ .from = try p.color("from", null), .to = try p.color("to", null) };
        }
        return out;
    }

    fn rect(p: *Parser, comptime key: [:0]const u8, base: ?overlay.Rect) Error!overlay.Rect {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return base orelse p.fail(key, "missing");
        if (t != lua.LUA_TTABLE) return p.fail(key, "expected { x, y, w, h }");
        const old = p.enter("{s}", .{key});
        defer p.leave(old);
        return .{
            .x = try p.int("x", null),
            .y = try p.int("y", null),
            .w = try p.int("w", null),
            .h = try p.int("h", null),
        };
    }

    fn point(p: *Parser, comptime key: [:0]const u8, base: ?overlay.Point) Error!overlay.Point {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return base orelse p.fail(key, "missing");
        if (t != lua.LUA_TTABLE) return p.fail(key, "expected { x, y }");
        const old = p.enter("{s}", .{key});
        defer p.leave(old);
        return .{ .x = try p.int("x", null), .y = try p.int("y", null) };
    }

    // null when not set
    fn size(p: *Parser, comptime key: [:0]const u8) Error!?Size {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return null;
        if (t != lua.LUA_TTABLE) return p.fail(key, "expected { w, h }");
        const old = p.enter("{s}", .{key});
        defer p.leave(old);
        const s: Size = .{ .w = try p.int("w", null), .h = try p.int("h", null) };
        if (s.w < 1 or s.h < 1 or s.w > max_size or s.h > max_size) return p.fail("", "expected a size between 1 and 16384");
        return s;
    }

    // null when not set
    fn positive(p: *Parser, comptime key: [:0]const u8) Error!?f64 {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return null;
        const v = lua.lua_tonumber(p.l, -1);
        if (t != lua.LUA_TNUMBER or !(v > 0) or !std.math.isFinite(v)) return p.fail(key, "expected a number above 0");
        return v;
    }

    fn number(p: *Parser, comptime key: [:0]const u8, base: ?f64) Error!f64 {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return base orelse p.fail(key, "missing");
        if (t != lua.LUA_TNUMBER) return p.fail(key, "expected a number");
        return lua.lua_tonumber(p.l, -1);
    }

    fn int(p: *Parser, comptime key: [:0]const u8, base: ?c_int) Error!c_int {
        const v = try p.number(key, if (base) |b| @floatFromInt(b) else null);
        if (!(v >= -1e8 and v <= 1e8)) return p.fail(key, "out of range");
        return @intFromFloat(v);
    }

    fn string(p: *Parser, comptime key: [:0]const u8, base: ?[]const u8) Error![]const u8 {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return base orelse p.fail(key, "missing");
        if (t != lua.LUA_TSTRING) return p.fail(key, "expected a string");
        return p.gpa.dupe(u8, lua.toString(p.l, -1));
    }

    // null when not set or empty
    fn cString(p: *Parser, comptime key: [:0]const u8) Error!?[:0]const u8 {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return null;
        if (t != lua.LUA_TSTRING) return p.fail(key, "expected a string");
        const s = lua.toString(p.l, -1);
        if (s.len == 0) return null;
        return try p.gpa.dupeSentinel(u8, s, 0);
    }

    fn color(p: *Parser, comptime key: [:0]const u8, base: ?[4]f32) Error![4]f32 {
        const t = p.get(key);
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return base orelse p.fail(key, "missing");
        if (t != lua.LUA_TSTRING) return p.fail(key, "expected a color");
        return parseColor(lua.toString(p.l, -1)) orelse return p.fail(key, "expected a color");
    }

    fn imagePath(p: *Parser, base: ?[:0]const u8) Error![:0]const u8 {
        const t = p.get("path");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return base orelse p.fail("path", "missing");
        if (t != lua.LUA_TSTRING) return p.fail("path", "expected a string");
        return p.resolvePath(lua.toString(p.l, -1));
    }

    // nyehehehehehehh
    fn keybinds(p: *Parser) Error![]const Keybind {
        const t = p.get("keybinds");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return &.{};
        if (t != lua.LUA_TTABLE) {
            log("config: keybinds: expected a table", .{});
            return error.InvalidConfig;
        }
        var out: std.ArrayList(Keybind) = .empty;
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

    fn rebinds(p: *Parser) Error![]const Rebind {
        const t = p.get("rebinds");
        defer lua.pop(p.l, 1);
        if (t == lua.LUA_TNIL) return &.{};
        if (t != lua.LUA_TTABLE) {
            log("config: rebinds: expected a table", .{});
            return error.InvalidConfig;
        }
        var out: std.ArrayList(Rebind) = .empty;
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

fn parseColor(s: []const u8) ?[4]f32 {
    if (s.len != 7 and s.len != 9) return null;
    if (s[0] != '#') return null;
    const v = std.fmt.parseInt(u32, s[1..], 16) catch return null;
    const rgba = if (s.len == 7) v << 8 | 0xff else v;
    var out: [4]f32 = undefined;
    for (&out, 0..) |*c, i| c.* = @as(f32, @floatFromInt(rgba >> @intCast(24 - 8 * i) & 0xff)) / 255;
    return out;
}
