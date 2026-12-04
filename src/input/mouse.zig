const std = @import("std");
const resolution = @import("../render.zig").resolution;

var captured = false;
// the game sees anchor_game plus the movement since anchor_real times speed, in whole steps
var anchor_real: [2]f64 = .{ 0, 0 };
var anchor_game: [2]f64 = .{ 0, 0 };
var last_real: [2]f64 = .{ 0, 0 };
var current_speed: f64 = 1;

pub fn setSpeed(speed_value: f64) void {
    // re-anchor so the new speed only applies from here
    if (captured) anchor(last_real, capturedPosition(last_real));
    current_speed = speed_value;
}

pub fn speed() f64 {
    return current_speed;
}

pub fn isCaptured() bool {
    return captured;
}

// position is the real cursor position when the game changes it
pub fn setCaptured(capture: bool, position: [2]f64) void {
    if (capture and !captured) anchor(position, position);
    captured = capture;
}

// the game moved a captured cursor itself
pub fn moved(position: [2]f64) void {
    anchor(position, position);
}

pub fn toGame(glfw_window: ?*anyopaque, real: [2]f64) [2]f64 {
    if (!captured) {
        const offset = resolution.cursorOffset(glfw_window);
        return .{ real[0] - offset[0], real[1] - offset[1] };
    }
    last_real = real;
    return capturedPosition(real);
}

fn anchor(real: [2]f64, game: [2]f64) void {
    anchor_real = real;
    anchor_game = game;
    last_real = real;
}

// menus aren't captured, so speed only ever applies to looking around
fn capturedPosition(real: [2]f64) [2]f64 {
    var game: [2]f64 = undefined;
    for (&game, real, anchor_real, anchor_game) |*game_axis, real_axis, real_anchor, game_anchor| {
        game_axis.* = if (current_speed == 1) real_axis + (game_anchor - real_anchor) else game_anchor + scale(real_axis - real_anchor);
    }
    return game;
}

// whole numbers only, a fractional turn breaks boat eye measurements
fn scale(distance: f64) f64 {
    const scaled = @abs(distance) * current_speed;
    return std.math.copysign(@floor(scaled + 1e-9), distance);
}
