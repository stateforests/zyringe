const window = @import("window.zig");

const PRESS = 1;
const KEY_F1 = 290;
const KEY_F2 = 291;
const KEY_F4 = 293;
const CURSOR = 0x00033001;
const CURSOR_DISABLED = 0x00034003;

pub const KeyCb = *const fn (?*anyopaque, c_int, c_int, c_int, c_int) callconv(.c) void;
pub const SetKeyCbFn = *const fn (?*anyopaque, ?KeyCb) callconv(.c) ?KeyCb;
pub const CursorFn = *const fn (?*anyopaque, ?*f64, ?*f64) callconv(.c) void;
pub const SetCursorFn = *const fn (?*anyopaque, f64, f64) callconv(.c) void;
pub const CursorCb = *const fn (?*anyopaque, f64, f64) callconv(.c) void;
pub const SetCursorCbFn = *const fn (?*anyopaque, ?CursorCb) callconv(.c) ?CursorCb;
pub const InputModeFn = *const fn (?*anyopaque, c_int, c_int) callconv(.c) void;
const ResBind = struct { key: c_int, w: c_int, h: c_int };

pub var real_set_key_cb: ?SetKeyCbFn = null;
pub var real_get_cursor_pos: ?CursorFn = null;
pub var real_set_cursor_pos: ?SetCursorFn = null;
pub var real_set_cursor_cb: ?SetCursorCbFn = null;
pub var real_set_input_mode: ?InputModeFn = null;

var game_key_cb: ?KeyCb = null;
var game_cursor_cb: ?CursorCb = null;

var cursor_disabled = false;

const res_binds = [_]ResBind{
    .{ .key = KEY_F1, .w = 340, .h = 1080 },
    .{ .key = KEY_F2, .w = 1920, .h = 300 },
    .{ .key = KEY_F4, .w = 384, .h = 16384 },
};

pub fn setKeyCallback(win: ?*anyopaque, cb: ?KeyCb) callconv(.c) ?KeyCb {
    const prev = game_key_cb;
    game_key_cb = cb;
    if (real_set_key_cb) |f| _ = f(win, if (cb != null) &keyCallback else null);
    return prev;
}

pub fn setCursorPosCallback(win: ?*anyopaque, cb: ?CursorCb) callconv(.c) ?CursorCb {
    const prev = game_cursor_cb;
    game_cursor_cb = cb;
    if (real_set_cursor_cb) |f| _ = f(win, &cursorCallback);
    return prev;
}

pub fn getCursorPos(win: ?*anyopaque, x: ?*f64, y: ?*f64) callconv(.c) void {
    var pos: [2]f64 = .{ 0, 0 };
    if (real_get_cursor_pos) |f| f(win, &pos[0], &pos[1]);
    const off = cursorOffset(win);
    if (x) |p| p.* = pos[0] - off[0];
    if (y) |p| p.* = pos[1] - off[1];
}

pub fn setCursorPos(win: ?*anyopaque, x: f64, y: f64) callconv(.c) void {
    const off = cursorOffset(win);
    if (real_set_cursor_pos) |f| f(win, x + off[0], y + off[1]);
}

pub fn setInputMode(win: ?*anyopaque, mode: c_int, value: c_int) callconv(.c) void {
    if (mode == CURSOR) cursor_disabled = value == CURSOR_DISABLED;
    if (real_set_input_mode) |f| f(win, mode, value);
}

fn keyCallback(win: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, mods: c_int) callconv(.c) void {
    for (res_binds) |b| {
        if (b.key != key) continue;
        if (action == PRESS) window.toggleResolution(b.w, b.h);
        return;
    }
    if (game_key_cb) |cb| cb(win, key, scancode, action, mods);
}

fn cursorOffset(win: ?*anyopaque) [2]f64 {
    // captured cursor only reports movement so it doesn't need an offset
    return if (cursor_disabled) .{ 0, 0 } else window.cursorOffset(win);
}

fn cursorCallback(win: ?*anyopaque, x: f64, y: f64) callconv(.c) void {
    const off = cursorOffset(win);
    if (game_cursor_cb) |cb| cb(win, x - off[0], y - off[1]);
}
