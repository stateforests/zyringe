const std = @import("std");

pub const KEY_LAST = 348;
pub const MOUSE_BUTTON_LAST = 7;
pub const MOD_SHIFT = 0x1;
pub const MOD_CTRL = 0x2;
pub const MOD_ALT = 0x4;
pub const MOD_SUPER = 0x8;
pub const MOD_MASK = MOD_SHIFT | MOD_CTRL | MOD_ALT | MOD_SUPER;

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

pub fn fromName(name: []const u8) ?Bind {
    if (name.len == 6 and std.ascii.eqlIgnoreCase(name[0..5], "Mouse")) {
        const n = std.fmt.charToDigit(name[5], 10) catch return null;
        if (n >= 1 and n <= MOUSE_BUTTON_LAST + 1) return .{ .button = n - 1 };
        return null;
    }
    return .{ .key = keyFromName(name) orelse return null };
}

pub fn modFromName(name: []const u8) ?c_int {
    const names = [_]struct { []const u8, c_int }{
        .{ "Shift", MOD_SHIFT }, .{ "Ctrl", MOD_CTRL }, .{ "Alt", MOD_ALT }, .{ "Super", MOD_SUPER },
    };
    for (names) |m| if (std.ascii.eqlIgnoreCase(m[0], name)) return m[1];
    return null;
}

// glfw loves to fight wth itself about if a mod key counts Lol
pub fn modOfKey(key: c_int) c_int {
    return switch (key) {
        340, 344 => MOD_SHIFT,
        341, 345 => MOD_CTRL,
        342, 346 => MOD_ALT,
        343, 347 => MOD_SUPER,
        else => 0,
    };
}

fn keyFromName(name: []const u8) ?c_int {
    if (name.len == 1 and std.ascii.isAlphanumeric(name[0])) return std.ascii.toUpper(name[0]);
    if (name.len == 3 and std.ascii.eqlIgnoreCase(name[0..2], "Kp") and std.ascii.isDigit(name[2])) return 320 + @as(c_int, name[2] - '0');
    if (name.len >= 2 and (name[0] == 'F' or name[0] == 'f')) {
        const n = std.fmt.parseInt(c_int, name[1..], 10) catch 0;
        if (n >= 1 and n <= 25) return 289 + n;
    }
    for (key_names) |k| if (std.ascii.eqlIgnoreCase(k[0], name)) return k[1];
    return null;
}
