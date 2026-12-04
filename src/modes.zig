const std = @import("std");
const config = @import("config.zig");
const resolution = @import("render.zig").resolution;
const input = @import("input.zig");

var active: usize = 0;
// switches wait for the end of the frame
var pending: ?usize = null;

pub fn current() *const config.Mode {
    return &config.current.modes[active];
}

pub fn set(name: []const u8) !void {
    pending = find(name) orelse return error.@"unknown mode";
}

// includes a switch that hasn't happened yet
pub fn get() []const u8 {
    return config.current.modes[next()].name;
}

pub fn reset() void {
    pending = normal();
}

pub fn toggle(name: []const u8) !void {
    const index = find(name) orelse return error.@"unknown mode";
    pending = if (next() == index) normal() else index;
}

pub fn mouseSpeed() f64 {
    return current().mouse_speed orelse config.current.mouse.speed;
}

pub fn applyPending() void {
    const index = pending orelse return;
    pending = null;
    if (index == active) return;
    active = index;
    apply();
}

// keeps the same mode across a reload when it still exists
pub fn loaded(previous: []const u8) void {
    pending = null;
    active = find(previous) orelse normal();
    apply();
}

fn apply() void {
    const wanted = current().resolution;
    if (!std.meta.eql(wanted, resolution.targetSize())) resolution.force(wanted);
    input.mouse.setSpeed(mouseSpeed());
}

fn next() usize {
    return pending orelse active;
}

fn normal() usize {
    return find("normal") orelse 0;
}

fn find(name: []const u8) ?usize {
    for (config.current.modes, 0..) |mode, index| if (std.mem.eql(u8, mode.name, name)) return index;
    return null;
}
