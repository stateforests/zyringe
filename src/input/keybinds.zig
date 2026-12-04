const std = @import("std");
const bind_module = @import("bind.zig");
const config = @import("../config.zig");
const lua = @import("../lua.zig");
const Bind = bind_module.Bind;

// null modifiers match any, and function is a reference into the lua registry
pub const Keybind = struct { bind: Bind, modifiers: ?c_int, function: c_int = 0 };

// like "Ctrl-Shift-F1", or "*-F1" for any modifiers
pub fn parse(text: []const u8) ?Keybind {
    var modifiers: ?c_int = 0;
    var parts = std.mem.splitScalar(u8, text, '-');
    var part = parts.next() orelse return null;
    while (parts.next()) |next| : (part = next) {
        if (std.mem.eql(u8, part, "*")) {
            modifiers = null;
        } else {
            const modifier = bind_module.modifierFromName(part) orelse return null;
            if (modifiers) |*flags| flags.* |= modifier;
        }
    }
    return .{ .bind = bind_module.fromName(part) orelse return null, .modifiers = modifiers };
}

// true if a keybind used the press, so the game shouldn't see it
pub fn run(bind: Bind, modifiers: c_int) bool {
    const own = switch (bind) {
        .key => |key| bind_module.modifierOfKey(key),
        .button => 0,
    };
    const keybind = find(bind, modifiers & bind_module.MOD_MASK & ~own) orelse return false;
    const state = config.lua_state orelse return false;
    lua.lua_rawgeti(state, lua.LUA_REGISTRYINDEX, keybind.function);
    // still used when the function errors
    if (!lua.call(state, 0, 1)) return true;
    defer lua.pop(state, 1);
    // returning false lets the game have it
    return !(lua.lua_type(state, -1) == lua.LUA_TBOOLEAN and lua.lua_toboolean(state, -1) == 0);
}

// an exact modifier match beats a "*" one
fn find(bind: Bind, modifiers: c_int) ?Keybind {
    var any_modifiers: ?Keybind = null;
    for (config.current.keybinds) |keybind| {
        if (!std.meta.eql(keybind.bind, bind)) continue;
        const wanted = keybind.modifiers orelse {
            if (any_modifiers == null) any_modifiers = keybind;
            continue;
        };
        if (wanted == modifiers) return keybind;
    }
    return any_modifiers;
}
