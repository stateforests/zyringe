const std = @import("std");
const resolution = @import("render.zig").resolution;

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

const KeyCallback = *const fn (?*anyopaque, c_int, c_int, c_int, c_int) callconv(.c) void;
const SetKeyCallbackFn = *const fn (?*anyopaque, ?KeyCallback) callconv(.c) ?KeyCallback;
const MouseButtonCallback = *const fn (?*anyopaque, c_int, c_int, c_int) callconv(.c) void;
const SetMouseButtonCallbackFn = *const fn (?*anyopaque, ?MouseButtonCallback) callconv(.c) ?MouseButtonCallback;
const CharCallback = *const fn (?*anyopaque, c_uint) callconv(.c) void;
const SetCharCallbackFn = *const fn (?*anyopaque, ?CharCallback) callconv(.c) ?CharCallback;
const CharModsCallback = *const fn (?*anyopaque, c_uint, c_int) callconv(.c) void;
const SetCharModsCallbackFn = *const fn (?*anyopaque, ?CharModsCallback) callconv(.c) ?CharModsCallback;
const CursorPosCallback = *const fn (?*anyopaque, f64, f64) callconv(.c) void;
const SetCursorPosCallbackFn = *const fn (?*anyopaque, ?CursorPosCallback) callconv(.c) ?CursorPosCallback;
const GetStateFn = *const fn (?*anyopaque, c_int) callconv(.c) c_int;
const GetKeyScancodeFn = *const fn (c_int) callconv(.c) c_int;
const GetCursorPosFn = *const fn (?*anyopaque, ?*f64, ?*f64) callconv(.c) void;
const SetCursorPosFn = *const fn (?*anyopaque, f64, f64) callconv(.c) void;
const SetInputModeFn = *const fn (?*anyopaque, c_int, c_int) callconv(.c) void;

pub var real_set_key_callback: ?SetKeyCallbackFn = null;
pub var real_set_mouse_button_callback: ?SetMouseButtonCallbackFn = null;
pub var real_set_char_callback: ?SetCharCallbackFn = null;
pub var real_set_char_mods_callback: ?SetCharModsCallbackFn = null;
pub var real_set_cursor_pos_callback: ?SetCursorPosCallbackFn = null;
pub var real_get_key: ?GetStateFn = null;
pub var real_get_key_scancode: ?GetKeyScancodeFn = null;
pub var real_get_mouse_button: ?GetStateFn = null;
pub var real_get_cursor_pos: ?GetCursorPosFn = null;
pub var real_set_cursor_pos: ?SetCursorPosFn = null;
pub var real_set_input_mode: ?SetInputModeFn = null;

var game_key_callback: ?KeyCallback = null;
var game_mouse_button_callback: ?MouseButtonCallback = null;
var game_char_callback: ?CharCallback = null;
var game_char_mods_callback: ?CharModsCallback = null;
var game_cursor_pos_callback: ?CursorPosCallback = null;
var game_window: ?*anyopaque = null;

var hidden_keys: Hidden(bind.KEY_LAST) = .{};
var hidden_buttons: Hidden(bind.MOUSE_BUTTON_LAST) = .{};
// glfw sends a key's text right after the key, this hides the text of a hidden key
var hide_characters = false;

// inputs a keybind used are kept from the game until they're released
fn Hidden(comptime last: c_int) type {
    return struct {
        bits: std.StaticBitSet(last + 1) = .empty,

        const Self = @This();

        // the press decides, its repeats and release follow
        fn update(hidden: *Self, code: c_int, action: c_int, used: bool) bool {
            if (code < 0 or code > last) return false;
            const index: usize = @intCast(code);
            if (action == PRESS) hidden.bits.setValue(index, used);
            const is_hidden = hidden.bits.isSet(index);
            if (action == RELEASE) hidden.bits.unset(index);
            return is_hidden;
        }

        fn contains(hidden: *const Self, code: c_int) bool {
            if (code < 0 or code > last) return false;
            return hidden.bits.isSet(@intCast(code));
        }
    };
}

pub fn setKeyCallback(glfw_window: ?*anyopaque, callback: ?KeyCallback) callconv(.c) ?KeyCallback {
    game_window = glfw_window;
    const previous = game_key_callback;
    game_key_callback = callback;
    if (real_set_key_callback) |real| _ = real(glfw_window, &keyCallback);
    return previous;
}

pub fn setMouseButtonCallback(glfw_window: ?*anyopaque, callback: ?MouseButtonCallback) callconv(.c) ?MouseButtonCallback {
    const previous = game_mouse_button_callback;
    game_mouse_button_callback = callback;
    if (real_set_mouse_button_callback) |real| _ = real(glfw_window, &mouseButtonCallback);
    return previous;
}

pub fn setCharCallback(glfw_window: ?*anyopaque, callback: ?CharCallback) callconv(.c) ?CharCallback {
    const previous = game_char_callback;
    game_char_callback = callback;
    if (real_set_char_callback) |real| _ = real(glfw_window, &charCallback);
    return previous;
}

pub fn setCharModsCallback(glfw_window: ?*anyopaque, callback: ?CharModsCallback) callconv(.c) ?CharModsCallback {
    const previous = game_char_mods_callback;
    game_char_mods_callback = callback;
    if (real_set_char_mods_callback) |real| _ = real(glfw_window, &charModsCallback);
    return previous;
}

pub fn setCursorPosCallback(glfw_window: ?*anyopaque, callback: ?CursorPosCallback) callconv(.c) ?CursorPosCallback {
    const previous = game_cursor_pos_callback;
    game_cursor_pos_callback = callback;
    if (real_set_cursor_pos_callback) |real| _ = real(glfw_window, &cursorPosCallback);
    return previous;
}

// always asks glfw too, so sticky keys still get cleared
pub fn getKey(glfw_window: ?*anyopaque, key: c_int) callconv(.c) c_int {
    const state = if (real_get_key) |real| real(glfw_window, key) else RELEASE;
    return polled(.{ .key = key }, state, hidden_keys.contains(key));
}

pub fn getMouseButton(glfw_window: ?*anyopaque, button: c_int) callconv(.c) c_int {
    const state = if (real_get_mouse_button) |real| real(glfw_window, button) else RELEASE;
    return polled(.{ .button = button }, state, hidden_buttons.contains(button));
}

pub fn getKeyScancode(key: c_int) callconv(.c) c_int {
    const real = real_get_key_scancode orelse return -1;
    return real(key);
}

pub const Backend = enum { wayland, x11 };

// glfw's wayland backend gives evdev scancodes, its x11 one gives xkb keycodes, which are 8 higher
pub fn backend() ?Backend {
    const KEY_A = 65;
    return switch (getKeyScancode(KEY_A)) {
        30 => .wayland,
        38 => .x11,
        else => null,
    };
}

pub fn getCursorPos(glfw_window: ?*anyopaque, x: ?*f64, y: ?*f64) callconv(.c) void {
    const game = mouse.toGame(glfw_window, realCursorPos(glfw_window));
    if (x) |pointer| pointer.* = game[0];
    if (y) |pointer| pointer.* = game[1];
}

pub fn setCursorPos(glfw_window: ?*anyopaque, x: f64, y: f64) callconv(.c) void {
    if (mouse.isCaptured()) {
        mouse.moved(.{ x, y });
        if (real_set_cursor_pos) |real| real(glfw_window, x, y);
        return;
    }
    const offset = resolution.cursorOffset(glfw_window);
    if (real_set_cursor_pos) |real| real(glfw_window, x + offset[0], y + offset[1]);
}

pub fn setInputMode(glfw_window: ?*anyopaque, mode: c_int, value: c_int) callconv(.c) void {
    if (real_set_input_mode) |real| real(glfw_window, mode, value);
    if (mode != CURSOR) return;
    mouse.setCaptured(value == CURSOR_DISABLED, realCursorPos(glfw_window));
}

// straight to the game
pub fn send(target: Bind) void {
    switch (target) {
        .key => |key| if (game_key_callback) |callback| {
            callback(game_window, key, 0, PRESS, 0);
            callback(game_window, key, 0, RELEASE, 0);
        },
        .button => |button| if (game_mouse_button_callback) |callback| {
            callback(game_window, button, PRESS, 0);
            callback(game_window, button, RELEASE, 0);
        },
    }
}

// physically holding whatever it's rebound to
pub fn isHeld(input: Bind) bool {
    const real, const code = switch (input) {
        .key => |key| .{ real_get_key, key },
        .button => |button| .{ real_get_mouse_button, button },
    };
    const get = real orelse return false;
    return get(game_window, code) == PRESS;
}

// once per frame
pub fn update() void {
    while (repeat.next()) |repeated| keyEvent(game_window, repeated.key, repeated.scancode, REPEAT, repeated.modifiers);
}

// what the game sees when it asks whether an input is held
fn polled(input: Bind, state: c_int, hidden: bool) c_int {
    if (hidden or rebinds.isSource(input)) return RELEASE;
    return if (rebinds.isTarget(input)) PRESS else state;
}

fn keyCallback(glfw_window: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, modifiers: c_int) callconv(.c) void {
    if (action == REPEAT and repeat.active()) return;
    keymap.track(scancode, action);
    repeat.track(key, scancode, action, modifiers);
    keyEvent(glfw_window, key, scancode, action, modifiers);
}

fn keyEvent(glfw_window: ?*anyopaque, key: c_int, scancode: c_int, action: c_int, modifiers: c_int) void {
    const used = action == PRESS and keybinds.run(.{ .key = key }, modifiers);
    const hidden = hidden_keys.update(key, action, used);
    // a rebound key's text would be the wrong key's
    hide_characters = hidden or forward(glfw_window, .{ .key = key }, scancode, action, modifiers);
    if (hide_characters or action == RELEASE) return;
    if (keymap.character(scancode)) |codepoint| typed(glfw_window, codepoint, modifiers);
}

// text from the configured layout, in place of the system's
fn typed(glfw_window: ?*anyopaque, codepoint: u32, modifiers: c_int) void {
    const game_modifiers = rebinds.gameModifiers(modifiers);
    if (game_char_mods_callback) |callback| callback(glfw_window, codepoint, game_modifiers);
    // glfw's plain char callback skips text typed with ctrl or alt
    if (game_modifiers & (bind.MOD_CTRL | bind.MOD_ALT) != 0) return;
    if (game_char_callback) |callback| callback(glfw_window, codepoint);
}

fn mouseButtonCallback(glfw_window: ?*anyopaque, button: c_int, action: c_int, modifiers: c_int) callconv(.c) void {
    const used = action == PRESS and keybinds.run(.{ .button = button }, modifiers);
    if (hidden_buttons.update(button, action, used)) return;
    _ = forward(glfw_window, .{ .button = button }, 0, action, modifiers);
}

fn charCallback(glfw_window: ?*anyopaque, codepoint: c_uint) callconv(.c) void {
    if (hide_characters or keymap.active()) return;
    if (game_char_callback) |callback| callback(glfw_window, codepoint);
}

fn charModsCallback(glfw_window: ?*anyopaque, codepoint: c_uint, modifiers: c_int) callconv(.c) void {
    if (hide_characters or keymap.active()) return;
    if (game_char_mods_callback) |callback| callback(glfw_window, codepoint, rebinds.gameModifiers(modifiers));
}

// true if the input was rebound to something else
fn forward(glfw_window: ?*anyopaque, source: Bind, scancode: c_int, action: c_int, modifiers: c_int) bool {
    const target = rebinds.route(source, action);
    const rebound = !std.meta.eql(target, source);
    // the scancode belongs to the physical key
    emit(glfw_window, target, if (rebound) 0 else scancode, action, rebinds.gameModifiers(modifiers));
    return rebound;
}

fn emit(glfw_window: ?*anyopaque, target: Bind, scancode: c_int, action: c_int, modifiers: c_int) void {
    switch (target) {
        .key => |key| if (game_key_callback) |callback| callback(glfw_window, key, scancode, action, modifiers),
        // mouse buttons don't repeat
        .button => |button| if (action != REPEAT) if (game_mouse_button_callback) |callback| callback(glfw_window, button, action, modifiers),
    }
}

fn realCursorPos(glfw_window: ?*anyopaque) [2]f64 {
    var position: [2]f64 = .{ 0, 0 };
    if (real_get_cursor_pos) |real| real(glfw_window, &position[0], &position[1]);
    return position;
}

fn cursorPosCallback(glfw_window: ?*anyopaque, x: f64, y: f64) callconv(.c) void {
    const game = mouse.toGame(glfw_window, .{ x, y });
    if (game_cursor_pos_callback) |callback| callback(glfw_window, game[0], game[1]);
}
