const std = @import("std");
const hooks = @import("../hooks.zig");
const config = @import("../config.zig");
const input = @import("../input.zig");
const log = std.log.scoped(.keymap);

const KEY_A = 65;
const XKB_KEY_UP = 0;
const XKB_KEY_DOWN = 1;

const library_name = "libxkbcommon.so.0";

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

var context: ?*Context = null;
var keymap: ?*Keymap = null;
var state: ?*State = null;
// rebuilt on the next key so a reload doesn't need glfw ready
var dirty = true;
// set from lua until reset or the next config reload, "" for the system layout
var override: ?[:0]const u8 = null;
var override_buffer: [64:0]u8 = undefined;
// glfw on wayland gives evdev codes, on x11 they're already xkb keycodes
var keycode_offset: ?u32 = null;

pub fn reload() void {
    dirty = true;
}

pub fn clearOverride() void {
    override = null;
    dirty = true;
}

// null goes back to the config's
pub fn setLayout(name: ?[]const u8) !void {
    if (name) |text| {
        if (text.len > override_buffer.len) return error.@"layout name is too long";
        @memcpy(override_buffer[0..text.len], text);
        override_buffer[text.len] = 0;
        override = override_buffer[0..text.len :0];
    } else override = null;
    rebuild();
    if (currentLayout() != null and state == null) return error.@"xkb can't build that layout";
}

// null for the system layout
pub fn currentLayout() ?[:0]const u8 {
    const layout = override orelse return config.current.keys.layout;
    return if (layout.len == 0) null else layout;
}

// the game's text comes from here instead of the system while true
pub fn active() bool {
    return state != null;
}

// every physical key event, before anything else sees it
pub fn track(scancode: c_int, action: c_int) void {
    if (dirty) rebuild();
    const current = state orelse return;
    if (action == input.REPEAT or scancode <= 0) return;
    _ = xkb.state_update_key(current, keycode(scancode), if (action == input.PRESS) XKB_KEY_DOWN else XKB_KEY_UP);
}

// null when the key types nothing
pub fn character(scancode: c_int) ?u32 {
    const current = state orelse return null;
    if (scancode <= 0) return null;
    const codepoint = xkb.state_key_get_utf32(current, keycode(scancode));
    // glfw drops control characters too
    if (codepoint < 32 or (codepoint > 126 and codepoint < 160)) return null;
    return codepoint;
}

fn keycode(scancode: c_int) u32 {
    return @as(u32, @intCast(scancode)) + keycode_offset.?;
}

fn rebuild() void {
    dirty = false;
    if (state) |current| xkb.state_unref(current);
    if (keymap) |current| xkb.keymap_unref(current);
    state = null;
    keymap = null;

    const layout = currentLayout() orelse return;
    if (context == null) {
        hooks.loadLibrary(xkb, library_name, "xkb_") catch |err| {
            log.err("disabled, {s}", .{@errorName(err)});
            return;
        };
        context = xkb.context_new(0) orelse {
            log.err("disabled, no xkb context", .{});
            return;
        };
    }
    if (keycode_offset == null) {
        keycode_offset = switch (input.getKeyScancode(KEY_A)) {
            30 => 8,
            38 => 0,
            else => {
                log.err("disabled, can't tell which scancodes glfw uses", .{});
                return;
            },
        };
    }
    const names: RuleNames = .{ .rules = null, .model = null, .layout = layout.ptr, .variant = null, .options = null };
    keymap = xkb.keymap_new_from_names(context.?, &names, 0) orelse {
        log.err("xkb can't build {s}", .{layout});
        return;
    };
    state = xkb.state_new(keymap.?);
    log.info("using {s}", .{layout});
}
