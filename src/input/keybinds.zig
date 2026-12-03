const std = @import("std");
const bind = @import("bind.zig");
const config = @import("../config.zig");
const lua = @import("../lua.zig");
const Bind = bind.Bind;

pub const Keybind = struct { bind: Bind, mods: ?c_int, ref: c_int = 0 };

pub fn parse(name: []const u8) ?Keybind {
    var mods: ?c_int = 0;
    var parts = std.mem.splitScalar(u8, name, '-');
    var part = parts.next() orelse return null;
    while (parts.next()) |next| : (part = next) {
        if (std.mem.eql(u8, part, "*")) {
            mods = null;
        } else {
            const m = bind.modFromName(part) orelse return null;
            if (mods) |*v| v.* |= m;
        }
    }
    return .{ .bind = bind.fromName(part) orelse return null, .mods = mods };
}

// true if the overlay used the press
pub fn run(which: Bind, mods: c_int) bool {
    const own = switch (which) {
        .key => |k| bind.modOfKey(k),
        .button => 0,
    };
    const kb = find(which, mods & bind.MOD_MASK & ~own) orelse return false;
    const l = config.state orelse return false;
    lua.lua_rawgeti(l, lua.LUA_REGISTRYINDEX, kb.ref);
    // press is still consumed even if it errors
    if (!lua.call(l, 0, 1)) return true;
    defer lua.pop(l, 1);
    return !(lua.lua_type(l, -1) == lua.LUA_TBOOLEAN and lua.lua_toboolean(l, -1) == 0);
}

fn find(which: Bind, mods: c_int) ?Keybind {
    var any: ?Keybind = null;
    for (config.current.keybinds) |kb| {
        if (!std.meta.eql(kb.bind, which)) continue;
        const m = kb.mods orelse {
            if (any == null) any = kb;
            continue;
        };
        if (m == mods) return kb;
    }
    return any;
}
