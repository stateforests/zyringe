const std = @import("std");
const hooks = @import("../hooks.zig");
const config = @import("../config.zig");
const input = @import("../input.zig");
const log = @import("../main.zig").log;

const KEY_A = 65;
const XKB_KEY_UP = 0;
const XKB_KEY_DOWN = 1;

const lib_name = "libxkbcommon.so.0";

const GetScancodeFn = *const fn (c_int) callconv(.c) c_int;

const Context = opaque {};
const Keymap = opaque {};
const State = opaque {};
const RuleNames = extern struct {
    rules: ?[*:0]const u8,
    model: ?[*:0]const u8,
    layout: ?[*:0]const u8,
    variant: ?[*:0]const u8,
    options: ?[*:0]const u8,
};

// c functions without their xkb_ prefix
const xkb = struct {
    pub var context_new: *const fn (c_int) callconv(.c) ?*Context = undefined;
    pub var keymap_new_from_names: *const fn (*Context, *const RuleNames, c_int) callconv(.c) ?*Keymap = undefined;
    pub var keymap_unref: *const fn (*Keymap) callconv(.c) void = undefined;
    pub var state_new: *const fn (*Keymap) callconv(.c) ?*State = undefined;
    pub var state_unref: *const fn (*State) callconv(.c) void = undefined;
    pub var state_update_key: *const fn (*State, u32, c_int) callconv(.c) c_int = undefined;
    pub var state_key_get_utf32: *const fn (*State, u32) callconv(.c) u32 = undefined;
};

pub var real_get_key_scancode: ?GetScancodeFn = null;

var context: ?*Context = null;
var keymap: ?*Keymap = null;
var state: ?*State = null;
var dirty = true;
var override: ?[:0]const u8 = null;
var override_buf: [64:0]u8 = undefined;
// glfw on wayland gives evdev codes, on x11 they're already xkb keycodes
var offset: ?u32 = null;

pub fn getKeyScancode(key: c_int) callconv(.c) c_int {
    const f = real_get_key_scancode orelse return -1;
    return f(key);
}

pub fn reload() void {
    override = null;
    dirty = true;
}

// null goes back to the config og
pub fn setLayout(name: ?[]const u8) !void {
    if (name) |n| {
        if (n.len > override_buf.len) return error.@"layout name is too long";
        @memcpy(override_buf[0..n.len], n);
        override_buf[n.len] = 0;
        override = override_buf[0..n.len :0];
    } else override = null;
    rebuild();
    if (layoutName() != null and state == null) return error.@"xkb can't build that layout";
}

pub fn active() bool {
    return state != null;
}

// key events before anything else sees it
pub fn track(scancode: c_int, action: c_int) void {
    if (dirty) rebuild();
    const s = state orelse return;
    if (action == input.REPEAT or scancode <= 0) return;
    _ = xkb.state_update_key(s, keycode(scancode), if (action == input.PRESS) XKB_KEY_DOWN else XKB_KEY_UP);
}

// null when the key types nothing
pub fn char(scancode: c_int) ?u32 {
    const s = state orelse return null;
    if (scancode <= 0) return null;
    const cp = xkb.state_key_get_utf32(s, keycode(scancode));
    // glfw drops these
    if (cp < 32 or (cp > 126 and cp < 160)) return null;
    return cp;
}

fn keycode(scancode: c_int) u32 {
    return @as(u32, @intCast(scancode)) + offset.?;
}

fn rebuild() void {
    dirty = false;
    if (state) |s| xkb.state_unref(s);
    if (keymap) |k| xkb.keymap_unref(k);
    state = null;
    keymap = null;

    const layout = layoutName() orelse return;
    if (context == null) {
        hooks.loadLibrary(xkb, lib_name, "xkb_") catch |err| {
            log("keymap disabled: {s}", .{@errorName(err)});
            return;
        };
        context = xkb.context_new(0) orelse {
            log("keymap disabled: no xkb context", .{});
            return;
        };
    }
    if (offset == null) {
        offset = switch (getKeyScancode(KEY_A)) {
            30 => 8,
            38 => 0,
            else => {
                log("keymap disabled: can't tell glfw's scancodes apart", .{});
                return;
            },
        };
    }
    const names: RuleNames = .{ .rules = null, .model = null, .layout = layout.ptr, .variant = null, .options = null };
    keymap = xkb.keymap_new_from_names(context.?, &names, 0) orelse {
        log("keymap: xkb failed to build layout", .{});
        return;
    };
    state = xkb.state_new(keymap.?);
    log("keymap: using {s}", .{layout});
}

fn layoutName() ?[:0]const u8 {
    const l = override orelse return config.current.keys.layout;
    return if (l.len == 0) null else l;
}
