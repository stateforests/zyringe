const std = @import("std");
const render = @import("render.zig");
const input = @import("input.zig");
const lua = @import("lua.zig");
const api = @import("api.zig");
const modes = @import("modes.zig");
const parse = @import("config/parse.zig");
const watch = @import("config/watch.zig");
const overlay = render.overlay;
const log = std.log.scoped(.config);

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
    resolution: ?render.resolution.Size = null,
    // null uses mouse.speed
    mouse_speed: ?f64 = null,
    mirrors: []const overlay.Mirror = &.{},
    images: []const overlay.Image = &.{},
    labels: []const overlay.Label = &.{},
};

pub var current: Config = .{};
// keybinds and listeners live here, so it's replaced along with the config
pub var lua_state: ?*lua.State = null;

var arena: ?std.heap.ArenaAllocator = null;
var directory_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
// empty when the config is disabled
var directory: [:0]const u8 = "";

pub fn load() void {
    lua.load() catch |err| {
        log.err("disabled, {s}", .{@errorName(err)});
        return;
    };
    directory = configDirectory(&directory_buffer) orelse {
        log.err("disabled, can't find the config directory", .{});
        return;
    };
    watch.start(directory);
    _ = reload();
}

// once per frame, true if a new config was loaded
pub fn update() bool {
    if (directory.len == 0 or !watch.changed(directory)) return false;
    return reload();
}

pub fn isPositive(value: f64) bool {
    return value > 0 and std.math.isFinite(value);
}

fn reload() bool {
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrintSentinel(&path_buffer, "{s}/config.lua", .{directory}, 0) catch return false;

    const state = lua.luaL_newstate() orelse {
        log.err("not loaded, out of memory", .{});
        return false;
    };
    // cleared first so the new config can set its own
    input.keymap.clearOverride();
    input.rebinds.setOverride(null);
    var next_arena = std.heap.ArenaAllocator.init(std.heap.c_allocator);
    const next = read(next_arena.allocator(), state, path) catch {
        lua.lua_close(state);
        next_arena.deinit();
        log.err("not loaded, keeping the old one", .{});
        return false;
    };
    const old_state = lua_state;
    const old_arena = arena;
    // lives in the old arena, so look it up before freeing
    const previous_mode = modes.get();
    lua_state = state;
    arena = next_arena;
    current = next;
    modes.loaded(previous_mode);
    input.keymap.reload();
    if (old_state) |old| lua.lua_close(old);
    if (old_arena) |old| old.deinit();
    log.info("loaded {d} modes, {d} keybinds, {d} rebinds", .{ next.modes.len, next.keybinds.len, next.rebinds.len });
    return true;
}

fn configDirectory(buffer: []u8) ?[:0]const u8 {
    if (std.c.getenv("XDG_CONFIG_HOME")) |xdg| {
        return std.fmt.bufPrintSentinel(buffer, "{s}/zyringe", .{std.mem.span(xdg)}, 0) catch null;
    }
    const home = std.c.getenv("HOME") orelse return null;
    return std.fmt.bufPrintSentinel(buffer, "{s}/.config/zyringe", .{std.mem.span(home)}, 0) catch null;
}

fn read(allocator: std.mem.Allocator, state: *lua.State, path: [:0]const u8) parse.Error!Config {
    lua.luaL_openlibs(state);
    lua.addSearchPath(state, directory);
    api.register(state);

    if (lua.luaL_loadfile(state, path) != 0) {
        log.err("{s}", .{lua.toString(state, -1)});
        return error.InvalidConfig;
    }
    if (!lua.call(state, 0, 1)) return error.InvalidConfig;
    defer lua.pop(state, 1);
    if (lua.lua_type(state, -1) != lua.LUA_TTABLE) {
        log.err("should return a table, got {s}", .{lua.typeName(state, -1)});
        return error.InvalidConfig;
    }
    return parse.root(allocator, state, directory);
}
