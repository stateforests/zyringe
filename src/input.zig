const std = @import("std");
const window = @import("render.zig").window;

pub const bind = @import("input/bind.zig");
pub const keybinds = @import("input/keybinds.zig");
pub const rebinds = @import("input/rebinds.zig");
pub const mouse = @import("input/mouse.zig");
pub const repeat = @import("input/repeat.zig");
pub const keymap = @import("input/keymap.zig");
pub const Bind = bind.Bind;

pub const RELEASE = 0;
pub const PRESS = 1;
pub const REPEAT = 2;
const CURSOR = 0x00033001;
const CURSOR_DISABLED = 0x00034003;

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

var game_window: ?*anyopaque = null;

var held_keys: Held(bind.KEY_LAST) = .{};
var held_buttons: Held(bind.MOUSE_BUTTON_LAST) = .{};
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
fn polled(which: Bind, state: c_int, hidden: bool) c_int {
    if (hidden or rebinds.isSource(which)) return RELEASE;
    return if (rebinds.isTarget(which)) PRESS else state;
}

pub fn getCursorPos(win: ?*anyopaque, x: ?*f64, y: ?*f64) callconv(.c) void {
    const game = mouse.toGame(win, realCursorPos(win));
    if (x) |p| p.* = game[0];
    if (y) |p| p.* = game[1];
}

pub fn setCursorPos(win: ?*anyopaque, x: f64, y: f64) callconv(.c) void {
    if (mouse.isCaptured()) {
        mouse.moved(.{ x, y });
        if (real_set_cursor_pos) |f| f(win, x, y);
        return;
    }
    const off = window.cursorOffset(win);
    if (real_set_cursor_pos) |f| f(win, x + off[0], y + off[1]);
}

pub fn setInputMode(win: ?*anyopaque, mode: c_int, value: c_int) callconv(.c) void {
    if (real_set_input_mode) |f| f(win, mode, value);
    if (mode != CURSOR) return;
    mouse.setCaptured(value == CURSOR_DISABLED, realCursorPos(win));
}

// skip keybinds
pub fn send(which: Bind) void {
    switch (which) {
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
pub fn isHeld(which: Bind) bool {
    const f, const code = switch (which) {
        .key => |k| .{ real_get_key, k },
        .button => |b| .{ real_get_button, b },
    };
    const get = f orelse return false;
    return get(game_window, code) == PRESS;
}

// once per frame
pub fn update() void {
    while (repeat.next()) |r| keyEvent(game_window, r.key, r.scancode, REPEAT, r.mods);
}

fn keyCallback(win: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, mods: c_int) callconv(.c) void {
    if (action == REPEAT and repeat.active()) return;
    keymap.track(scancode, action);
    repeat.track(key, scancode, action, mods);
    keyEvent(win, key, scancode, action, mods);
}

fn keyEvent(win: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, mods: c_int) void {
    const used = action == PRESS and keybinds.run(.{ .key = key }, mods);
    const hidden = held_keys.update(key, action, used);
    // a rebound key's text would be the wrong key's
    hide_chars = hidden or forward(win, .{ .key = key }, scancode, action, mods);
    if (hide_chars or action == RELEASE) return;
    if (keymap.char(scancode)) |cp| typed(win, cp, mods);
}

// text from xkb layout
fn typed(win: ?*anyopaque, codepoint: u32, mods: c_int) void {
    const m = rebinds.gameMods(mods);
    if (game_char_mods_cb) |cb| cb(win, codepoint, m);
    if (m & (bind.MOD_CTRL | bind.MOD_ALT) != 0) return;
    if (game_char_cb) |cb| cb(win, codepoint);
}

fn buttonCallback(win: ?*anyopaque, button: c_int, action: c_int, mods: c_int) callconv(.c) void {
    const used = action == PRESS and keybinds.run(.{ .button = button }, mods);
    if (held_buttons.update(button, action, used)) return;
    _ = forward(win, .{ .button = button }, 0, action, mods);
}

fn charCallback(win: ?*anyopaque, codepoint: c_uint) callconv(.c) void {
    if (hide_chars or keymap.active()) return;
    if (game_char_cb) |cb| cb(win, codepoint);
}

fn charModsCallback(win: ?*anyopaque, codepoint: c_uint, mods: c_int) callconv(.c) void {
    if (hide_chars or keymap.active()) return;
    if (game_char_mods_cb) |cb| cb(win, codepoint, rebinds.gameMods(mods));
}

// intercepting key sends for rebind functionality
fn forward(win: ?*anyopaque, source: Bind, scancode: c_int, action: c_int, mods: c_int) bool {
    const target = rebinds.route(source, action);
    const rebound = !std.meta.eql(target, source);
    // scancode belongs to the physical key
    emit(win, target, if (rebound) 0 else scancode, action, rebinds.gameMods(mods));
    return rebound;
}

fn emit(win: ?*anyopaque, which: Bind, scancode: c_int, action: c_int, mods: c_int) void {
    switch (which) {
        .key => |k| if (game_key_cb) |cb| cb(win, k, scancode, action, mods),
        // mouse buttons have no repeat rate
        .button => |b| if (action != REPEAT) if (game_button_cb) |cb| cb(win, b, action, mods),
    }
}

fn realCursorPos(win: ?*anyopaque) [2]f64 {
    var pos: [2]f64 = .{ 0, 0 };
    if (real_get_cursor_pos) |f| f(win, &pos[0], &pos[1]);
    return pos;
}

fn cursorCallback(win: ?*anyopaque, x: f64, y: f64) callconv(.c) void {
    const game = mouse.toGame(win, .{ x, y });
    if (game_cursor_cb) |cb| cb(win, game[0], game[1]);
}
