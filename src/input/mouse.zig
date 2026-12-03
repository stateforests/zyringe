const std = @import("std");
const config = @import("../config.zig");
const window = @import("../render.zig").window;

var cursor_disabled = false;
// game sees anchor_game + whole(movement since anchor_real * speed)
var anchor_real: [2]f64 = .{ 0, 0 };
var anchor_game: [2]f64 = .{ 0, 0 };
var last_real: [2]f64 = .{ 0, 0 };
var mouse_speed: f64 = 1;

pub fn setSpeed(s: f64) void {
    if (cursor_disabled) anchor(last_real, captured(last_real));
    mouse_speed = s;
}

pub fn speed() f64 {
    return mouse_speed;
}

pub fn resetSpeed() void {
    setSpeed(config.current.mouse.speed);
}

pub fn isCaptured() bool {
    return cursor_disabled;
}

// pos is the real cursor position when the mode changes
pub fn setCaptured(disabled: bool, pos: [2]f64) void {
    if (disabled and !cursor_disabled) anchor(pos, pos);
    cursor_disabled = disabled;
}

// the game moved a captured cursor
pub fn moved(pos: [2]f64) void {
    anchor(pos, pos);
}

pub fn toGame(win: ?*anyopaque, real: [2]f64) [2]f64 {
    if (!cursor_disabled) {
        const off = window.cursorOffset(win);
        return .{ real[0] - off[0], real[1] - off[1] };
    }
    last_real = real;
    return captured(real);
}

fn anchor(real: [2]f64, game: [2]f64) void {
    anchor_real = real;
    anchor_game = game;
    last_real = real;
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
fn scale(moved_by: f64) f64 {
    const v = @abs(moved_by) * mouse_speed;
    return std.math.copysign(@floor(v + 1e-9), moved_by);
}
