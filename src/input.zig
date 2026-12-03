const std = @import("std");
const window = @import("window.zig");
const config = @import("config.zig");
const lua = @import("lua.zig");

const RELEASE = 0;
const PRESS = 1;
const REPEAT = 2;
const CURSOR = 0x00033001;
const CURSOR_DISABLED = 0x00034003;
const KEY_LAST = 348;
const MOUSE_BUTTON_LAST = 7;
const MOD_SHIFT = 0x1;
const MOD_CTRL = 0x2;
const MOD_ALT = 0x4;
const MOD_SUPER = 0x8;
const MOD_MASK = MOD_SHIFT | MOD_CTRL | MOD_ALT | MOD_SUPER;

pub const KeyCb = *const fn (?*anyopaque, c_int, c_int, c_int, c_int) callconv(.c) void;
pub const SetKeyCbFn = *const fn (?*anyopaque, ?KeyCb) callconv(.c) ?KeyCb;
pub const ButtonCb = *const fn (?*anyopaque, c_int, c_int, c_int) callconv(.c) void;
pub const SetButtonCbFn = *const fn (?*anyopaque, ?ButtonCb) callconv(.c) ?ButtonCb;
pub const CharCb = *const fn (?*anyopaque, c_uint) callconv(.c) void;
pub const SetCharCbFn = *const fn (?*anyopaque, ?CharCb) callconv(.c) ?CharCb;
pub const CharModsCb = *const fn (?*anyopaque, c_uint, c_int) callconv(.c) void;
pub const SetCharModsCbFn = *const fn (?*anyopaque, ?CharModsCb) callconv(.c) ?CharModsCb;
pub const GetStateFn = *const fn (?*anyopaque, c_int) callconv(.c) c_int;
pub const CursorFn = *const fn (?*anyopaque, ?*f64, ?*f64) callconv(.c) void;
pub const SetCursorFn = *const fn (?*anyopaque, f64, f64) callconv(.c) void;
pub const CursorCb = *const fn (?*anyopaque, f64, f64) callconv(.c) void;
pub const SetCursorCbFn = *const fn (?*anyopaque, ?CursorCb) callconv(.c) ?CursorCb;
pub const InputModeFn = *const fn (?*anyopaque, c_int, c_int) callconv(.c) void;

pub const Bind = union(enum) { key: c_int, button: c_int };
pub const Keybind = struct { bind: Bind, mods: ?c_int, ref: c_int = 0 };
pub const Rebind = struct { from: Bind, to: Bind };

pub var real_set_key_cb: ?SetKeyCbFn = null;
pub var real_set_button_cb: ?SetButtonCbFn = null;
pub var real_set_char_cb: ?SetCharCbFn = null;
pub var real_set_char_mods_cb: ?SetCharModsCbFn = null;
pub var real_get_key: ?GetStateFn = null;
pub var real_get_button: ?GetStateFn = null;
pub var real_get_cursor_pos: ?CursorFn = null;
pub var real_set_cursor_pos: ?SetCursorFn = null;
pub var real_set_cursor_cb: ?SetCursorCbFn = null;
pub var real_set_input_mode: ?InputModeFn = null;

var game_key_cb: ?KeyCb = null;
var game_button_cb: ?ButtonCb = null;
var game_char_cb: ?CharCb = null;
var game_char_mods_cb: ?CharModsCb = null;
var game_cursor_cb: ?CursorCb = null;

var cursor_disabled = false;
// game sees anchor_game + whole(movement since anchor_real * speed)
var anchor_real: [2]f64 = .{ 0, 0 };
var anchor_game: [2]f64 = .{ 0, 0 };
var last_real: [2]f64 = .{ 0, 0 };
var mouse_speed: f64 = 1;
var game_window: ?*anyopaque = null;

// input rebind mapping
var rebound_keys: [KEY_LAST + 1]?Bind = @splat(null);
var rebound_buttons: [MOUSE_BUTTON_LAST + 1]?Bind = @splat(null);

var held_keys: Held(KEY_LAST) = .{};
var held_buttons: Held(MOUSE_BUTTON_LAST) = .{};
// glfw sends key itself -> key text
var hide_chars = false;

// inputs held are kept from the game until release
fn Held(comptime last: c_int) type {
    return struct {
        bits: std.StaticBitSet(last + 1) = .empty,

        const Self = @This();

        // initial press dictates everything
        fn update(s: *Self, code: c_int, action: c_int, used: bool) bool {
            if (code < 0 or code > last) return false;
            const i: usize = @intCast(code);
            if (action == PRESS) s.bits.setValue(i, used);
            const hidden = s.bits.isSet(i);
            if (action == RELEASE) s.bits.unset(i);
            return hidden;
        }

        fn has(s: *const Self, code: c_int) bool {
            if (code < 0 or code > last) return false;
            return s.bits.isSet(@intCast(code));
        }
    };
}

const key_names = [_]struct { []const u8, c_int }{
    .{ "Space", 32 },       .{ "Apostrophe", 39 },   .{ "Comma", 44 },        .{ "Minus", 45 },
    .{ "Period", 46 },      .{ "Slash", 47 },        .{ "Semicolon", 59 },    .{ "Equal", 61 },
    .{ "LeftBracket", 91 }, .{ "Backslash", 92 },    .{ "RightBracket", 93 }, .{ "Grave", 96 },
    .{ "Escape", 256 },     .{ "Enter", 257 },       .{ "Tab", 258 },         .{ "Backspace", 259 },
    .{ "Insert", 260 },     .{ "Delete", 261 },      .{ "Right", 262 },       .{ "Left", 263 },
    .{ "Down", 264 },       .{ "Up", 265 },          .{ "PageUp", 266 },      .{ "PageDown", 267 },
    .{ "Home", 268 },       .{ "End", 269 },         .{ "CapsLock", 280 },    .{ "ScrollLock", 281 },
    .{ "NumLock", 282 },    .{ "PrintScreen", 283 }, .{ "Pause", 284 },       .{ "KpDecimal", 330 },
    .{ "KpDivide", 331 },   .{ "KpMultiply", 332 },  .{ "KpSubtract", 333 },  .{ "KpAdd", 334 },
    .{ "KpEnter", 335 },    .{ "KpEqual", 336 },     .{ "LeftShift", 340 },   .{ "LeftCtrl", 341 },
    .{ "LeftAlt", 342 },    .{ "LeftSuper", 343 },   .{ "RightShift", 344 },  .{ "RightCtrl", 345 },
    .{ "RightAlt", 346 },   .{ "RightSuper", 347 },  .{ "Menu", 348 },
};

pub fn bindFromName(name: []const u8) ?Bind {
    if (name.len == 6 and std.ascii.eqlIgnoreCase(name[0..5], "Mouse")) {
        const n = std.fmt.charToDigit(name[5], 10) catch return null;
        if (n >= 1 and n <= MOUSE_BUTTON_LAST + 1) return .{ .button = n - 1 };
        return null;
    }
    return .{ .key = keyFromName(name) orelse return null };
}

pub fn parseKeybind(name: []const u8) ?Keybind {
    var mods: ?c_int = 0;
    var parts = std.mem.splitScalar(u8, name, '-');
    var part = parts.next() orelse return null;
    while (parts.next()) |next| : (part = next) {
        if (std.mem.eql(u8, part, "*")) {
            mods = null;
        } else {
            const m = modFromName(part) orelse return null;
            if (mods) |*v| v.* |= m;
        }
    }
    return .{ .bind = bindFromName(part) orelse return null, .mods = mods };
}

fn modFromName(name: []const u8) ?c_int {
    const names = [_]struct { []const u8, c_int }{
        .{ "Shift", MOD_SHIFT }, .{ "Ctrl", MOD_CTRL }, .{ "Alt", MOD_ALT }, .{ "Super", MOD_SUPER },
    };
    for (names) |m| if (std.ascii.eqlIgnoreCase(m[0], name)) return m[1];
    return null;
}

// glfw loves to fight wth itself about if a mod key counts Lol
fn modOfKey(key: c_int) c_int {
    return switch (key) {
        340, 344 => MOD_SHIFT,
        341, 345 => MOD_CTRL,
        342, 346 => MOD_ALT,
        343, 347 => MOD_SUPER,
        else => 0,
    };
}

fn keyFromName(name: []const u8) ?c_int {
    if (name.len == 1 and std.ascii.isAlphanumeric(name[0])) return std.ascii.toUpper(name[0]);
    if (name.len == 3 and std.ascii.eqlIgnoreCase(name[0..2], "Kp") and std.ascii.isDigit(name[2])) return 320 + @as(c_int, name[2] - '0');
    if (name.len >= 2 and (name[0] == 'F' or name[0] == 'f')) {
        const n = std.fmt.parseInt(c_int, name[1..], 10) catch 0;
        if (n >= 1 and n <= 25) return 289 + n;
    }
    for (key_names) |k| if (std.ascii.eqlIgnoreCase(k[0], name)) return k[1];
    return null;
}

pub fn setKeyCallback(win: ?*anyopaque, cb: ?KeyCb) callconv(.c) ?KeyCb {
    game_window = win;
    const prev = game_key_cb;
    game_key_cb = cb;
    if (real_set_key_cb) |f| _ = f(win, &keyCallback);
    return prev;
}

pub fn setMouseButtonCallback(win: ?*anyopaque, cb: ?ButtonCb) callconv(.c) ?ButtonCb {
    const prev = game_button_cb;
    game_button_cb = cb;
    if (real_set_button_cb) |f| _ = f(win, &buttonCallback);
    return prev;
}

pub fn setCharCallback(win: ?*anyopaque, cb: ?CharCb) callconv(.c) ?CharCb {
    const prev = game_char_cb;
    game_char_cb = cb;
    if (real_set_char_cb) |f| _ = f(win, &charCallback);
    return prev;
}

pub fn setCharModsCallback(win: ?*anyopaque, cb: ?CharModsCb) callconv(.c) ?CharModsCb {
    const prev = game_char_mods_cb;
    game_char_mods_cb = cb;
    if (real_set_char_mods_cb) |f| _ = f(win, &charModsCallback);
    return prev;
}

pub fn setCursorPosCallback(win: ?*anyopaque, cb: ?CursorCb) callconv(.c) ?CursorCb {
    const prev = game_cursor_cb;
    game_cursor_cb = cb;
    if (real_set_cursor_cb) |f| _ = f(win, &cursorCallback);
    return prev;
}

// always query real state so glfw's sticky keys still get cleared
pub fn getKey(win: ?*anyopaque, key: c_int) callconv(.c) c_int {
    const state = if (real_get_key) |f| f(win, key) else RELEASE;
    return polled(.{ .key = key }, state, held_keys.has(key));
}

pub fn getMouseButton(win: ?*anyopaque, button: c_int) callconv(.c) c_int {
    const state = if (real_get_button) |f| f(win, button) else RELEASE;
    return polled(.{ .button = button }, state, held_buttons.has(button));
}

// what game sees when it requests held inputs
fn polled(bind: Bind, state: c_int, hidden: bool) c_int {
    if (hidden) return RELEASE;
    if (reboundSlot(bind)) |slot| if (slot.* != null) return RELEASE;
    return if (isReboundTarget(bind)) PRESS else state;
}

pub fn getCursorPos(win: ?*anyopaque, x: ?*f64, y: ?*f64) callconv(.c) void {
    const game = toGame(win, realCursorPos(win));
    if (x) |p| p.* = game[0];
    if (y) |p| p.* = game[1];
}

pub fn setCursorPos(win: ?*anyopaque, x: f64, y: f64) callconv(.c) void {
    if (cursor_disabled) {
        anchor(.{ x, y }, .{ x, y });
        if (real_set_cursor_pos) |f| f(win, x, y);
        return;
    }
    const off = window.cursorOffset(win);
    if (real_set_cursor_pos) |f| f(win, x + off[0], y + off[1]);
}

pub fn setInputMode(win: ?*anyopaque, mode: c_int, value: c_int) callconv(.c) void {
    if (real_set_input_mode) |f| f(win, mode, value);
    if (mode != CURSOR) return;
    const disabled = value == CURSOR_DISABLED;
    if (disabled and !cursor_disabled) {
        const pos = realCursorPos(win);
        anchor(pos, pos);
    }
    cursor_disabled = disabled;
}

pub fn setMouseSpeed(speed: f64) void {
    if (cursor_disabled) anchor(last_real, captured(last_real));
    mouse_speed = speed;
}

pub fn mouseSpeed() f64 {
    return mouse_speed;
}

pub fn resetMouseSpeed() void {
    setMouseSpeed(config.current.mouse.speed);
}

// skip keybinds
pub fn send(bind: Bind) void {
    switch (bind) {
        .key => |k| if (game_key_cb) |cb| {
            cb(game_window, k, 0, PRESS, 0);
            cb(game_window, k, 0, RELEASE, 0);
        },
        .button => |b| if (game_button_cb) |cb| {
            cb(game_window, b, PRESS, 0);
            cb(game_window, b, RELEASE, 0);
        },
    }
}

// physically held
pub fn isHeld(bind: Bind) bool {
    const f, const code = switch (bind) {
        .key => |k| .{ real_get_key, k },
        .button => |b| .{ real_get_button, b },
    };
    const get = f orelse return false;
    return get(game_window, code) == PRESS;
}

// true if the overlay used the press
fn pressed(bind: Bind, mods: c_int) bool {
    const own = switch (bind) {
        .key => |k| modOfKey(k),
        .button => 0,
    };
    const kb = findKeybind(bind, mods & MOD_MASK & ~own) orelse return false;
    const l = config.state orelse return false;
    lua.lua_rawgeti(l, lua.LUA_REGISTRYINDEX, kb.ref);
    // press is still consumed even if it errors
    if (!lua.call(l, 0, 1)) return true;
    defer lua.pop(l, 1);
    return !(lua.lua_type(l, -1) == lua.LUA_TBOOLEAN and lua.lua_toboolean(l, -1) == 0);
}

fn findKeybind(bind: Bind, mods: c_int) ?Keybind {
    var any: ?Keybind = null;
    for (config.current.keybinds) |kb| {
        if (!std.meta.eql(kb.bind, bind)) continue;
        const m = kb.mods orelse {
            if (any == null) any = kb;
            continue;
        };
        if (m == mods) return kb;
    }
    return any;
}

// keybinds still see physical inputs
fn keyCallback(win: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, mods: c_int) callconv(.c) void {
    const used = action == PRESS and pressed(.{ .key = key }, mods);
    const hidden = held_keys.update(key, action, used);
    // a rebound key's text would be the wrong key's
    hide_chars = hidden or forward(win, .{ .key = key }, scancode, action, mods);
}

fn buttonCallback(win: ?*anyopaque, button: c_int, action: c_int, mods: c_int) callconv(.c) void {
    const used = action == PRESS and pressed(.{ .button = button }, mods);
    if (held_buttons.update(button, action, used)) return;
    _ = forward(win, .{ .button = button }, 0, action, mods);
}

fn charCallback(win: ?*anyopaque, codepoint: c_uint) callconv(.c) void {
    if (hide_chars) return;
    if (game_char_cb) |cb| cb(win, codepoint);
}

fn charModsCallback(win: ?*anyopaque, codepoint: c_uint, mods: c_int) callconv(.c) void {
    if (hide_chars) return;
    if (game_char_mods_cb) |cb| cb(win, codepoint, gameMods(mods));
}

// intercepting key sends for rebind functionality
fn forward(win: ?*anyopaque, source: Bind, scancode: c_int, action: c_int, mods: c_int) bool {
    const slot = reboundSlot(source) orelse {
        emit(win, source, scancode, action, gameMods(mods));
        return false;
    };
    if (action == PRESS) slot.* = findRebind(source);
    const target = slot.* orelse source;
    if (action == RELEASE) slot.* = null;
    const rebound = !std.meta.eql(target, source);
    // scancode belongs to the physical key
    emit(win, target, if (rebound) 0 else scancode, action, gameMods(mods));
    return rebound;
}

fn emit(win: ?*anyopaque, bind: Bind, scancode: c_int, action: c_int, mods: c_int) void {
    switch (bind) {
        .key => |k| if (game_key_cb) |cb| cb(win, k, scancode, action, mods),
        // mouse buttons have no repeat rate
        .button => |b| if (action != REPEAT) if (game_button_cb) |cb| cb(win, b, action, mods),
    }
}

fn findRebind(source: Bind) ?Bind {
    for (config.current.rebinds) |r| if (std.meta.eql(r.from, source)) return r.to;
    return null;
}

fn reboundSlot(bind: Bind) ?*?Bind {
    return switch (bind) {
        .key => |k| if (k >= 0 and k <= KEY_LAST) &rebound_keys[@intCast(k)] else null,
        .button => |b| if (b >= 0 and b <= MOUSE_BUTTON_LAST) &rebound_buttons[@intCast(b)] else null,
    };
}

fn isReboundTarget(bind: Bind) bool {
    for (rebound_keys) |t| if (t) |target| if (std.meta.eql(target, bind)) return true;
    for (rebound_buttons) |t| if (t) |target| if (std.meta.eql(target, bind)) return true;
    return false;
}

// modifiers as the game should see them
fn gameMods(mods: c_int) c_int {
    var m = mods;
    for (rebound_keys, 0..) |t, source| if (t) |_| {
        m &= ~modOfKey(@intCast(source));
    };
    for (rebound_keys ++ rebound_buttons) |t| if (t) |target| switch (target) {
        .key => |k| m |= modOfKey(k),
        .button => {},
    };
    return m;
}

fn realCursorPos(win: ?*anyopaque) [2]f64 {
    var pos: [2]f64 = .{ 0, 0 };
    if (real_get_cursor_pos) |f| f(win, &pos[0], &pos[1]);
    return pos;
}

fn anchor(real: [2]f64, game: [2]f64) void {
    anchor_real = real;
    anchor_game = game;
    last_real = real;
}

fn toGame(win: ?*anyopaque, real: [2]f64) [2]f64 {
    if (!cursor_disabled) {
        const off = window.cursorOffset(win);
        return .{ real[0] - off[0], real[1] - off[1] };
    }
    last_real = real;
    return captured(real);
}

// menu is not affected by sensitivity
fn captured(real: [2]f64) [2]f64 {
    var game: [2]f64 = undefined;
    for (&game, real, anchor_real, anchor_game) |*g, r, ar, ag| {
        g.* = if (mouse_speed == 1) r + (ag - ar) else ag + scale(r - ar);
    }
    return game;
}

// forces whole numbers otherwise boat eye dies in cold blood
fn scale(moved: f64) f64 {
    const v = @abs(moved) * mouse_speed;
    return std.math.copysign(@floor(v + 1e-9), moved);
}

fn cursorCallback(win: ?*anyopaque, x: f64, y: f64) callconv(.c) void {
    const game = toGame(win, .{ x, y });
    if (game_cursor_cb) |cb| cb(win, game[0], game[1]);
}
