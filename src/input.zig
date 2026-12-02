const std = @import("std");
const window = @import("window.zig");
const config = @import("config.zig");

const PRESS = 1;
const CURSOR = 0x00033001;
const CURSOR_DISABLED = 0x00034003;

pub const KeyCb = *const fn (?*anyopaque, c_int, c_int, c_int, c_int) callconv(.c) void;
pub const SetKeyCbFn = *const fn (?*anyopaque, ?KeyCb) callconv(.c) ?KeyCb;
pub const CursorFn = *const fn (?*anyopaque, ?*f64, ?*f64) callconv(.c) void;
pub const SetCursorFn = *const fn (?*anyopaque, f64, f64) callconv(.c) void;
pub const CursorCb = *const fn (?*anyopaque, f64, f64) callconv(.c) void;
pub const SetCursorCbFn = *const fn (?*anyopaque, ?CursorCb) callconv(.c) ?CursorCb;
pub const InputModeFn = *const fn (?*anyopaque, c_int, c_int) callconv(.c) void;
pub const Resolution = struct { key: c_int, w: c_int, h: c_int };

pub var real_set_key_cb: ?SetKeyCbFn = null;
pub var real_get_cursor_pos: ?CursorFn = null;
pub var real_set_cursor_pos: ?SetCursorFn = null;
pub var real_set_cursor_cb: ?SetCursorCbFn = null;
pub var real_set_input_mode: ?InputModeFn = null;

var game_key_cb: ?KeyCb = null;
var game_cursor_cb: ?CursorCb = null;

var cursor_disabled = false;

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

pub fn keyFromName(name: []const u8) ?c_int {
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
    for (config.current.resolutions) |r| {
        if (r.key != key) continue;
        if (action == PRESS) window.toggleResolution(r.w, r.h);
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
