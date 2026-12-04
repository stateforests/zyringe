const std = @import("std");

pub const KEY_LAST = 348;
pub const MOUSE_BUTTON_LAST = 7;
pub const MOD_SHIFT = 0x1;
pub const MOD_CTRL = 0x2;
pub const MOD_ALT = 0x4;
pub const MOD_SUPER = 0x8;
pub const MOD_MASK = MOD_SHIFT | MOD_CTRL | MOD_ALT | MOD_SUPER;

const KEY_KP_0 = 320;
const KEY_F1 = 290;
const max_function_key = 25;

pub const Bind = union(enum) { key: c_int, button: c_int };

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

const modifier_names = [_]struct { []const u8, c_int }{
    .{ "Shift", MOD_SHIFT }, .{ "Ctrl", MOD_CTRL }, .{ "Alt", MOD_ALT }, .{ "Super", MOD_SUPER },
};

pub fn fromName(text: []const u8) ?Bind {
    if (text.len == 6 and std.ascii.eqlIgnoreCase(text[0..5], "Mouse")) {
        const number = std.fmt.charToDigit(text[5], 10) catch return null;
        if (number >= 1 and number <= MOUSE_BUTTON_LAST + 1) return .{ .button = number - 1 };
        return null;
    }
    return .{ .key = keyFromName(text) orelse return null };
}

// the name fromName reads back, "?" for keys without one
pub fn name(bind: Bind, buffer: *[16]u8) []const u8 {
    const key = switch (bind) {
        .button => |button| return std.fmt.bufPrint(buffer, "Mouse{d}", .{button + 1}) catch "?",
        .key => |code| code,
    };
    if ((key >= 'A' and key <= 'Z') or (key >= '0' and key <= '9')) return std.fmt.bufPrint(buffer, "{c}", .{@as(u8, @intCast(key))}) catch "?";
    if (key >= KEY_KP_0 and key <= KEY_KP_0 + 9) return std.fmt.bufPrint(buffer, "Kp{d}", .{key - KEY_KP_0}) catch "?";
    if (key >= KEY_F1 and key < KEY_F1 + max_function_key) return std.fmt.bufPrint(buffer, "F{d}", .{key - KEY_F1 + 1}) catch "?";
    for (key_names) |entry| if (entry[1] == key) return entry[0];
    return "?";
}

pub fn modifierFromName(text: []const u8) ?c_int {
    for (modifier_names) |entry| if (std.ascii.eqlIgnoreCase(entry[0], text)) return entry[1];
    return null;
}

// glfw's modifier flags don't always include the modifier key being pressed itself
pub fn modifierOfKey(key: c_int) c_int {
    return switch (key) {
        340, 344 => MOD_SHIFT,
        341, 345 => MOD_CTRL,
        342, 346 => MOD_ALT,
        343, 347 => MOD_SUPER,
        else => 0,
    };
}

fn keyFromName(text: []const u8) ?c_int {
    if (text.len == 1 and std.ascii.isAlphanumeric(text[0])) return std.ascii.toUpper(text[0]);
    if (text.len == 3 and std.ascii.eqlIgnoreCase(text[0..2], "Kp") and std.ascii.isDigit(text[2])) return KEY_KP_0 + @as(c_int, text[2] - '0');
    if (text.len >= 2 and (text[0] == 'F' or text[0] == 'f')) {
        const number = std.fmt.parseInt(c_int, text[1..], 10) catch 0;
        if (number >= 1 and number <= max_function_key) return KEY_F1 + number - 1;
    }
    for (key_names) |entry| if (std.ascii.eqlIgnoreCase(entry[0], text)) return entry[1];
    return null;
}
