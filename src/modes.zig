const std = @import("std");
const config = @import("config.zig");
const window = @import("render.zig").window;
const input = @import("input.zig");

var active: usize = 0;
var pending: ?usize = null;

pub fn current() *const config.Mode {
    return &config.current.modes[active];
}

pub fn set(name: []const u8) !void {
    pending = find(name) orelse return error.@"unknown mode";
}

pub fn get() []const u8 {
    return config.current.modes[target()].name;
}

pub fn reset() void {
    pending = normal();
}

pub fn toggle(name: []const u8) !void {
    const i = find(name) orelse return error.@"unknown mode";
    pending = if (target() == i) normal() else i;
}

pub fn mouseSpeed() f64 {
    return current().mouse_speed orelse config.current.mouse.speed;
}

pub fn applyPending() void {
    const i = pending orelse return;
    pending = null;
    if (i == active) return;
    active = i;
    const m = current();
    if (m.resolution) |r| window.forceResolution(r.w, r.h) else window.resetResolution();
    input.mouse.setSpeed(mouseSpeed());
}

pub fn loaded() void {
    pending = null;
    active = normal();
    if (window.targetResolution() != null) window.resetResolution();
    input.mouse.setSpeed(mouseSpeed());
}

fn target() usize {
    return pending orelse active;
}

fn normal() usize {
    return find("normal") orelse 0;
}

fn find(name: []const u8) ?usize {
    for (config.current.modes, 0..) |m, i| if (std.mem.eql(u8, m.name, name)) return i;
    return null;
}
