const std = @import("std");
const render = @import("render.zig");
const input = @import("input.zig");
const lua = @import("lua.zig");
const api = @import("api.zig");
const modes = @import("modes.zig");
const parse = @import("config/parse.zig");
const watch = @import("config/watch.zig");
const overlay = render.overlay;
const log = @import("main.zig").log;

pub const Config = struct {
    mouse: Mouse = .{},
    keys: Keys = .{},
    // always has one called normal
    modes: []const Mode = &.{.{ .name = "normal" }},
    keybinds: []const input.keybinds.Keybind = &.{},
    rebinds: []const input.rebinds.Rebind = &.{},
};

pub const Mouse = struct { speed: f64 = 1 };
pub const Keys = struct {
    repeat_rate: ?f64 = null,
    repeat_delay: ?f64 = null,
    layout: ?[:0]const u8 = null,
};

pub const Mode = struct {
    name: []const u8,
    // null uses the window size
    resolution: ?render.window.Size = null,
    // null uses mouse.speed
    mouse_speed: ?f64 = null,
    mirrors: []const overlay.Mirror = &.{},
    images: []const overlay.Image = &.{},
    labels: []const overlay.Label = &.{},
};

pub var current: Config = .{};
pub var state: ?*lua.State = null;
var arena: ?std.heap.ArenaAllocator = null;

var dir_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
// empty when the config is disabled
var dir: [:0]const u8 = "";

pub fn load() void {
    lua.load() catch |err| {
        log("config disabled: {s}", .{@errorName(err)});
        return;
    };
    dir = configDir(&dir_buf) orelse {
        log("config disabled: can't find config directory", .{});
        return;
    };
    watch.start(dir);
    _ = reload();
}

// once per frame, true if a new config was loaded
pub fn update() bool {
    if (dir.len == 0 or !watch.changed(dir)) return false;
    return reload();
}

fn reload() bool {
    var path_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrintSentinel(&path_buf, "{s}/config.lua", .{dir}, 0) catch return false;

    const l = lua.luaL_newstate() orelse {
        log("config not loaded: out of memory", .{});
        return false;
    };
    var next = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    const cfg = read(next.allocator(), l, path) catch {
        lua.lua_close(l);
        next.deinit();
        log("config not loaded", .{});
        return false;
    };
    // keep old config in the event of failure
    const old_state = state;
    const old_arena = arena;
    // lives in the old arena, so look it up before freeing
    const previous = modes.get();
    state = l;
    arena = next;
    current = cfg;
    modes.loaded(previous);
    input.keymap.reload();
    input.rebinds.reload();
    if (old_state) |old| lua.lua_close(old);
    if (old_arena) |a| a.deinit();
    log("config loaded: {d} modes, {d} keybinds, {d} rebinds", .{ cfg.modes.len, cfg.keybinds.len, cfg.rebinds.len });
    return true;
}

fn configDir(buf: []u8) ?[:0]const u8 {
    if (std.c.getenv("XDG_CONFIG_HOME")) |xdg| {
        return std.fmt.bufPrintSentinel(buf, "{s}/zyringe", .{std.mem.span(xdg)}, 0) catch null;
    }
    const home = std.c.getenv("HOME") orelse return null;
    return std.fmt.bufPrintSentinel(buf, "{s}/.config/zyringe", .{std.mem.span(home)}, 0) catch null;
}

fn read(gpa: std.mem.Allocator, l: *lua.State, path: [:0]const u8) parse.Error!Config {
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
        log("config: should return a table, got {s}", .{lua.typeName(l, -1)});
        return error.InvalidConfig;
    }
    return parse.root(gpa, l, dir);
}
