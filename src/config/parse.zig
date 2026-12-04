const std = @import("std");
const config = @import("../config.zig");
const lua = @import("../lua.zig");
const input = @import("../input.zig");
const render = @import("../render.zig");
const overlay = render.overlay;
const log = std.log.scoped(.config);

const Size = render.resolution.Size;
const Mirror = overlay.Mirror;
const Image = overlay.Image;
const Label = overlay.Label;
const Keybind = input.keybinds.Keybind;
const Rebind = input.rebinds.Rebind;

pub const Error = error{ InvalidConfig, OutOfMemory };

const max_size = 16384;
const max_int = 1e8;

fn Named(comptime T: type) type {
    return struct { name: []const u8, value: T };
}

// mirrors, images and labels are defined once by name, then picked by modes
const Definitions = struct {
    mirrors: []const Named(Mirror),
    images: []const Named(Image),
    labels: []const Named(Label),
};

// reads the table config.lua returned, on top of the stack
pub fn root(allocator: std.mem.Allocator, state: *lua.State, directory: []const u8) Error!config.Config {
    var parser: Parser = .{ .state = state, .allocator = allocator, .directory = directory };
    try parser.only(&.{ "mirrors", "images", "labels", "input", "modes", "keybinds", "rebinds" }, 0);
    const definitions: Definitions = .{
        .mirrors = try parser.definitions(Mirror, "mirrors", Parser.mirror),
        .images = try parser.definitions(Image, "images", Parser.image),
        .labels = try parser.definitions(Label, "labels", Parser.label),
    };
    const input_section = try parser.inputSection();
    return .{
        .mouse = input_section.mouse,
        .keys = input_section.keys,
        .modes = try parser.modes(definitions),
        .keybinds = try parser.keybinds(),
        .rebinds = try parser.rebinds(),
    };
}

// every read is from the table on top of the lua stack
const Parser = struct {
    state: *lua.State,
    allocator: std.mem.Allocator,
    directory: []const u8,
    // where an error happened, like modes.tall.mirrors[2]
    path_buffer: [256]u8 = undefined,
    path_length: usize = 0,

    fn enter(parser: *Parser, comptime format: []const u8, arguments: anytype) usize {
        const old_length = parser.path_length;
        var dot_length: usize = 0;
        if (old_length > 0 and format[0] != '[' and old_length < parser.path_buffer.len) {
            parser.path_buffer[old_length] = '.';
            dot_length = 1;
        }
        const added = std.fmt.bufPrint(parser.path_buffer[old_length + dot_length ..], format, arguments) catch "";
        parser.path_length = old_length + dot_length + added.len;
        return old_length;
    }

    fn leave(parser: *Parser, old_length: usize) void {
        parser.path_length = old_length;
    }

    fn fail(parser: *Parser, field: []const u8, comptime format: []const u8, arguments: anytype) Error {
        const path = parser.path_buffer[0..parser.path_length];
        const dot = if (path.len > 0 and field.len > 0) "." else "";
        var buffer: [256]u8 = undefined;
        const message = std.fmt.bufPrint(&buffer, format, arguments) catch format;
        if (path.len == 0 and field.len == 0) {
            log.err("{s}", .{message});
        } else {
            log.err("{s}{s}{s}: {s}", .{ path, dot, field, message });
        }
        return error.InvalidConfig;
    }

    // pushes the field, pop it when done
    fn get(parser: *Parser, comptime key: [:0]const u8) c_int {
        lua.lua_getfield(parser.state, -1, key);
        return lua.lua_type(parser.state, -1);
    }

    // typos would otherwise be silently ignored. list_length is how many [n] entries are allowed
    fn only(parser: *Parser, comptime fields: []const []const u8, list_length: usize) Error!void {
        lua.lua_pushnil(parser.state);
        while (lua.lua_next(parser.state, -2) != 0) {
            // drop the value, leaving the key for lua_next
            lua.pop(parser.state, 1);
            switch (lua.lua_type(parser.state, -1)) {
                lua.LUA_TSTRING => {
                    const name = lua.toString(parser.state, -1);
                    if (!listed(fields, name)) {
                        lua.pop(parser.state, 1);
                        if (fields.len == 0) return parser.fail(name, "lists can't have named entries", .{});
                        return parser.fail(name, "unknown field", .{});
                    }
                },
                lua.LUA_TNUMBER => {
                    const index = lua.lua_tonumber(parser.state, -1);
                    if (!(index >= 1 and index <= @as(f64, @floatFromInt(list_length)) and index == @trunc(index))) {
                        lua.pop(parser.state, 1);
                        return parser.fail("", "unexpected list entry [{d}]", .{index});
                    }
                },
                else => {
                    lua.pop(parser.state, 1);
                    return parser.fail("", "unexpected entry", .{});
                },
            }
        }
    }

    // { name = { ... }, ... }
    fn definitions(parser: *Parser, comptime T: type, comptime key: [:0]const u8, comptime item: fn (*Parser, ?T) Error!T) Error![]const Named(T) {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return &.{};
        if (value_type != lua.LUA_TTABLE) return parser.fail(key, "expected a table", .{});
        var list: std.ArrayList(Named(T)) = .empty;
        lua.lua_pushnil(parser.state);
        while (lua.lua_next(parser.state, -2) != 0) {
            defer lua.pop(parser.state, 1);
            if (lua.lua_type(parser.state, -2) != lua.LUA_TSTRING) return parser.fail(key, "expected names as keys", .{});
            const name = try parser.allocator.dupe(u8, lua.toString(parser.state, -2));
            const old_length = parser.enter("{s}.{s}", .{ key, name });
            defer parser.leave(old_length);
            if (lua.lua_type(parser.state, -1) != lua.LUA_TTABLE) return parser.fail("", "expected a table", .{});
            try list.append(parser.allocator, .{ .name = name, .value = try item(parser, null) });
        }
        return list.toOwnedSlice(parser.allocator);
    }

    // { "eye", { "pie", target = { ... } } }, in draw order
    fn picks(parser: *Parser, comptime T: type, comptime key: [:0]const u8, comptime noun: []const u8, named: []const Named(T), comptime item: fn (*Parser, ?T) Error!T) Error![]const T {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return &.{};
        if (value_type != lua.LUA_TTABLE) return parser.fail(key, "expected a list", .{});
        const list = try parser.allocator.alloc(T, lua.lua_objlen(parser.state, -1));
        const old_length = parser.enter("{s}", .{key});
        defer parser.leave(old_length);
        try parser.only(&.{}, list.len);
        for (list, 0..) |*entry, index| {
            lua.lua_rawgeti(parser.state, -1, @intCast(index + 1));
            defer lua.pop(parser.state, 1);
            const old_item_length = parser.enter("[{d}]", .{index + 1});
            defer parser.leave(old_item_length);
            switch (lua.lua_type(parser.state, -1)) {
                lua.LUA_TSTRING => entry.* = try parser.lookup(T, noun, named, lua.toString(parser.state, -1)),
                lua.LUA_TTABLE => {
                    lua.lua_rawgeti(parser.state, -1, 1);
                    const has_name = lua.lua_type(parser.state, -1) == lua.LUA_TSTRING;
                    const base = if (has_name) parser.lookup(T, noun, named, lua.toString(parser.state, -1)) else error.InvalidConfig;
                    lua.pop(parser.state, 1);
                    if (!has_name) return parser.fail("", "expected the " ++ noun ++ " name first", .{});
                    // fields given here replace the definition's
                    entry.* = try item(parser, try base);
                },
                else => return parser.fail("", "expected a " ++ noun ++ " name", .{}),
            }
        }
        return list;
    }

    fn lookup(parser: *Parser, comptime T: type, comptime noun: []const u8, named: []const Named(T), name: []const u8) Error!T {
        for (named) |definition| if (std.mem.eql(u8, definition.name, name)) return definition.value;
        return parser.fail("", "unknown " ++ noun ++ " \"{s}\"", .{name});
    }

    fn modes(parser: *Parser, named: Definitions) Error![]const config.Mode {
        var list: std.ArrayList(config.Mode) = .empty;
        const value_type = parser.get("modes");
        defer lua.pop(parser.state, 1);
        if (value_type != lua.LUA_TNIL and value_type != lua.LUA_TTABLE) return parser.fail("modes", "expected a table", .{});
        if (value_type == lua.LUA_TTABLE) {
            lua.lua_pushnil(parser.state);
            while (lua.lua_next(parser.state, -2) != 0) {
                defer lua.pop(parser.state, 1);
                if (lua.lua_type(parser.state, -2) != lua.LUA_TSTRING) return parser.fail("modes", "expected names as keys", .{});
                const name = try parser.allocator.dupe(u8, lua.toString(parser.state, -2));
                const old_length = parser.enter("modes.{s}", .{name});
                defer parser.leave(old_length);
                if (lua.lua_type(parser.state, -1) != lua.LUA_TTABLE) return parser.fail("", "expected a table", .{});
                try list.append(parser.allocator, try parser.mode(name, named));
            }
        }
        for (list.items) |mode_entry| if (std.mem.eql(u8, mode_entry.name, "normal")) return list.toOwnedSlice(parser.allocator);
        try list.append(parser.allocator, .{ .name = "normal" });
        return list.toOwnedSlice(parser.allocator);
    }

    fn mode(parser: *Parser, name: []const u8, named: Definitions) Error!config.Mode {
        try parser.only(&.{ "resolution", "mouse", "mirrors", "images", "labels" }, 0);
        const result: config.Mode = .{
            .name = name,
            .resolution = try parser.size("resolution"),
            .mouse_speed = try parser.mouse(),
            .mirrors = try parser.picks(Mirror, "mirrors", "mirror", named.mirrors, mirror),
            .images = try parser.picks(Image, "images", "image", named.images, image),
            .labels = try parser.picks(Label, "labels", "label", named.labels, label),
        };
        if (result.resolution != null and std.mem.eql(u8, name, "normal")) return parser.fail("resolution", "normal uses the window size", .{});
        // mirrors copy from the forced resolution
        if (result.resolution == null and result.mirrors.len > 0) return parser.fail("mirrors", "mirrors need a resolution", .{});
        return result;
    }

    fn mirror(parser: *Parser, base: ?Mirror) Error!Mirror {
        try parser.only(&.{ "source", "target", "recolors", "tolerance" }, @intFromBool(base != null));
        return .{
            .source = try parser.rect("source", if (base) |defaults| defaults.source else null),
            .target = try parser.rect("target", if (base) |defaults| defaults.target else null),
            .recolors = try parser.recolors(if (base) |defaults| defaults.recolors else &.{}),
            .tolerance = @floatCast(try parser.number("tolerance", if (base) |defaults| defaults.tolerance else 0.01)),
        };
    }

    fn image(parser: *Parser, base: ?Image) Error!Image {
        try parser.only(&.{ "path", "target" }, @intFromBool(base != null));
        return .{
            .path = try parser.imagePath(if (base) |defaults| defaults.path else null),
            .target = try parser.rect("target", if (base) |defaults| defaults.target else null),
        };
    }

    fn label(parser: *Parser, base: ?Label) Error!Label {
        try parser.only(&.{ "text", "target", "size", "color" }, @intFromBool(base != null));
        return .{
            .text = try parser.string("text", if (base) |defaults| defaults.text else null),
            .target = try parser.point("target", if (base) |defaults| defaults.target else null),
            .size = try parser.int("size", if (base) |defaults| defaults.size else 16),
            .color = try parser.color("color", if (base) |defaults| defaults.color else .{ 1, 1, 1, 1 }),
        };
    }

    fn inputSection(parser: *Parser) Error!struct { mouse: config.Mouse, keys: config.Keys } {
        const value_type = parser.get("input");
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return .{ .mouse = .{}, .keys = .{} };
        if (value_type != lua.LUA_TTABLE) return parser.fail("input", "expected a table", .{});
        const old_length = parser.enter("input", .{});
        defer parser.leave(old_length);
        try parser.only(&.{ "mouse", "keys" }, 0);
        return .{ .mouse = .{ .speed = (try parser.mouse()) orelse 1 }, .keys = try parser.keys() };
    }

    // the speed in a mouse table, null when not set
    fn mouse(parser: *Parser) Error!?f64 {
        const value_type = parser.get("mouse");
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return null;
        if (value_type != lua.LUA_TTABLE) return parser.fail("mouse", "expected a table", .{});
        const old_length = parser.enter("mouse", .{});
        defer parser.leave(old_length);
        try parser.only(&.{"speed"}, 0);
        return parser.positive("speed");
    }

    fn keys(parser: *Parser) Error!config.Keys {
        const value_type = parser.get("keys");
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return .{};
        if (value_type != lua.LUA_TTABLE) return parser.fail("keys", "expected a table", .{});
        const old_length = parser.enter("keys", .{});
        defer parser.leave(old_length);
        try parser.only(&.{ "repeat_rate", "repeat_delay", "layout" }, 0);
        const result: config.Keys = .{
            .repeat_rate = try parser.positive("repeat_rate"),
            .repeat_delay = try parser.positive("repeat_delay"),
            .layout = try parser.cString("layout"),
        };
        if ((result.repeat_rate == null) != (result.repeat_delay == null)) return parser.fail("", "repeat_rate and repeat_delay go together", .{});
        return result;
    }

    fn recolors(parser: *Parser, base: []const overlay.Recolor) Error![]const overlay.Recolor {
        const value_type = parser.get("recolors");
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return base;
        if (value_type != lua.LUA_TTABLE) return parser.fail("recolors", "expected a list", .{});
        const count = lua.lua_objlen(parser.state, -1);
        if (count > overlay.max_recolors) return parser.fail("recolors", "expected at most {d} colors", .{overlay.max_recolors});
        const list = try parser.allocator.alloc(overlay.Recolor, count);
        const old_length = parser.enter("recolors", .{});
        defer parser.leave(old_length);
        try parser.only(&.{}, count);
        for (list, 0..) |*recolor, index| {
            lua.lua_rawgeti(parser.state, -1, @intCast(index + 1));
            defer lua.pop(parser.state, 1);
            const old_item_length = parser.enter("[{d}]", .{index + 1});
            defer parser.leave(old_item_length);
            if (lua.lua_type(parser.state, -1) != lua.LUA_TTABLE) return parser.fail("", "expected a table", .{});
            try parser.only(&.{ "from", "to" }, 0);
            recolor.* = .{ .from = try parser.color("from", null), .to = try parser.color("to", null) };
        }
        return list;
    }

    fn rect(parser: *Parser, comptime key: [:0]const u8, base: ?overlay.Rect) Error!overlay.Rect {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return base orelse parser.fail(key, "missing", .{});
        if (value_type != lua.LUA_TTABLE) return parser.fail(key, "expected {{ x, y, w, h }}", .{});
        const old_length = parser.enter("{s}", .{key});
        defer parser.leave(old_length);
        try parser.only(&.{ "x", "y", "w", "h" }, 0);
        return .{
            .x = try parser.int("x", null),
            .y = try parser.int("y", null),
            .width = try parser.int("w", null),
            .height = try parser.int("h", null),
        };
    }

    fn point(parser: *Parser, comptime key: [:0]const u8, base: ?overlay.Point) Error!overlay.Point {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return base orelse parser.fail(key, "missing", .{});
        if (value_type != lua.LUA_TTABLE) return parser.fail(key, "expected {{ x, y }}", .{});
        const old_length = parser.enter("{s}", .{key});
        defer parser.leave(old_length);
        try parser.only(&.{ "x", "y" }, 0);
        return .{ .x = try parser.int("x", null), .y = try parser.int("y", null) };
    }

    // null when not set
    fn size(parser: *Parser, comptime key: [:0]const u8) Error!?Size {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return null;
        if (value_type != lua.LUA_TTABLE) return parser.fail(key, "expected {{ w, h }}", .{});
        const old_length = parser.enter("{s}", .{key});
        defer parser.leave(old_length);
        try parser.only(&.{ "w", "h" }, 0);
        const result: Size = .{ .width = try parser.int("w", null), .height = try parser.int("h", null) };
        if (result.width < 1 or result.height < 1 or result.width > max_size or result.height > max_size) {
            return parser.fail("", "expected a size between 1 and {d}", .{max_size});
        }
        return result;
    }

    // null when not set
    fn positive(parser: *Parser, comptime key: [:0]const u8) Error!?f64 {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return null;
        const value = lua.lua_tonumber(parser.state, -1);
        if (value_type != lua.LUA_TNUMBER or !config.isPositive(value)) return parser.fail(key, "expected a number above 0", .{});
        return value;
    }

    fn number(parser: *Parser, comptime key: [:0]const u8, base: ?f64) Error!f64 {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return base orelse parser.fail(key, "missing", .{});
        if (value_type != lua.LUA_TNUMBER) return parser.fail(key, "expected a number", .{});
        return lua.lua_tonumber(parser.state, -1);
    }

    fn int(parser: *Parser, comptime key: [:0]const u8, base: ?c_int) Error!c_int {
        const value = try parser.number(key, if (base) |defaults| @floatFromInt(defaults) else null);
        if (!(value >= -max_int and value <= max_int)) return parser.fail(key, "out of range", .{});
        return @intFromFloat(value);
    }

    fn string(parser: *Parser, comptime key: [:0]const u8, base: ?[]const u8) Error![]const u8 {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return base orelse parser.fail(key, "missing", .{});
        if (value_type != lua.LUA_TSTRING) return parser.fail(key, "expected a string", .{});
        return parser.allocator.dupe(u8, lua.toString(parser.state, -1));
    }

    // null when not set or empty
    fn cString(parser: *Parser, comptime key: [:0]const u8) Error!?[:0]const u8 {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return null;
        if (value_type != lua.LUA_TSTRING) return parser.fail(key, "expected a string", .{});
        const value = lua.toString(parser.state, -1);
        if (value.len == 0) return null;
        return try parser.allocator.dupeSentinel(u8, value, 0);
    }

    fn color(parser: *Parser, comptime key: [:0]const u8, base: ?[4]f32) Error![4]f32 {
        const value_type = parser.get(key);
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return base orelse parser.fail(key, "missing", .{});
        if (value_type != lua.LUA_TSTRING) return parser.fail(key, "expected a color", .{});
        return parseColor(lua.toString(parser.state, -1)) orelse parser.fail(key, "expected a color like \"#rrggbb\"", .{});
    }

    fn imagePath(parser: *Parser, base: ?[:0]const u8) Error![:0]const u8 {
        const value_type = parser.get("path");
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return base orelse parser.fail("path", "missing", .{});
        if (value_type != lua.LUA_TSTRING) return parser.fail("path", "expected a string", .{});
        return parser.resolvePath(lua.toString(parser.state, -1));
    }

    fn keybinds(parser: *Parser) Error![]const Keybind {
        const value_type = parser.get("keybinds");
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return &.{};
        if (value_type != lua.LUA_TTABLE) return parser.fail("keybinds", "expected a table", .{});
        var list: std.ArrayList(Keybind) = .empty;
        lua.lua_pushnil(parser.state);
        // no pop at the end of each loop, luaL_ref already took the function
        while (lua.lua_next(parser.state, -2) != 0) {
            if (lua.lua_type(parser.state, -2) != lua.LUA_TSTRING) return parser.fail("keybinds", "expected key names as keys", .{});
            const name = lua.toString(parser.state, -2);
            const old_length = parser.enter("keybinds[\"{s}\"]", .{name});
            defer parser.leave(old_length);
            var keybind = input.keybinds.parse(name) orelse return parser.fail("", "unknown key or modifier", .{});
            if (lua.lua_type(parser.state, -1) != lua.LUA_TFUNCTION) return parser.fail("", "expected a function", .{});
            keybind.function = lua.luaL_ref(parser.state, lua.LUA_REGISTRYINDEX);
            try list.append(parser.allocator, keybind);
        }
        return list.toOwnedSlice(parser.allocator);
    }

    fn rebinds(parser: *Parser) Error![]const Rebind {
        const value_type = parser.get("rebinds");
        defer lua.pop(parser.state, 1);
        if (value_type == lua.LUA_TNIL) return &.{};
        if (value_type != lua.LUA_TTABLE) return parser.fail("rebinds", "expected a table", .{});
        var list: std.ArrayList(Rebind) = .empty;
        lua.lua_pushnil(parser.state);
        while (lua.lua_next(parser.state, -2) != 0) {
            defer lua.pop(parser.state, 1);
            var bad_name: []const u8 = "";
            const rebind = input.rebinds.read(parser.state, &bad_name) catch |err| switch (err) {
                error.NotAName => return parser.fail("rebinds", "expected key names, got {s}", .{bad_name}),
                error.UnknownKey => return parser.fail("rebinds", "unknown key \"{s}\"", .{bad_name}),
            };
            try list.append(parser.allocator, rebind);
        }
        return list.toOwnedSlice(parser.allocator);
    }

    // relative paths start at the config directory
    fn resolvePath(parser: *Parser, raw: []const u8) Error![:0]const u8 {
        if (std.mem.startsWith(u8, raw, "~/")) {
            const home = std.mem.span(std.c.getenv("HOME") orelse return parser.fail("path", "can't expand ~ without HOME", .{}));
            return std.fmt.allocPrintSentinel(parser.allocator, "{s}/{s}", .{ home, raw[2..] }, 0);
        }
        if (std.mem.startsWith(u8, raw, "/")) return parser.allocator.dupeSentinel(u8, raw, 0);
        return std.fmt.allocPrintSentinel(parser.allocator, "{s}/{s}", .{ parser.directory, raw }, 0);
    }
};

// "#rrggbb" or "#rrggbbaa"
fn parseColor(text: []const u8) ?[4]f32 {
    if (text.len != 7 and text.len != 9) return null;
    if (text[0] != '#') return null;
    const value = std.fmt.parseInt(u32, text[1..], 16) catch return null;
    const rgba = if (text.len == 7) value << 8 | 0xff else value;
    var channels: [4]f32 = undefined;
    for (&channels, 0..) |*channel, index| channel.* = @as(f32, @floatFromInt(rgba >> @intCast(24 - 8 * index) & 0xff)) / 255;
    return channels;
}

fn listed(names: []const []const u8, name: []const u8) bool {
    for (names) |listed_name| if (std.mem.eql(u8, listed_name, name)) return true;
    return false;
}
