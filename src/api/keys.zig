const input = @import("../input.zig");
const lua = @import("../lua.zig");
const rebinds_module = input.rebinds;

pub const functions = .{
    .{ "send", send },
    .{ "held", held },
};

pub const groups = .{
    .{ "layout", layout },
    .{ "rebinds", rebinds },
};

// skips keybinds and rebinds
fn send(name: []const u8) !void {
    input.send(try bindFromName(name));
}

// physically holding whatever it's rebound to
fn held(name: []const u8) !bool {
    return input.isHeld(try bindFromName(name));
}

fn bindFromName(name: []const u8) !input.Bind {
    return input.bind.fromName(name) orelse error.@"unknown key";
}

// until reset or the next config reload
const layout = struct {
    pub const functions = .{
        .{ "set", set },
        .{ "get", get },
        .{ "reset", reset },
    };

    // "" for the system layout
    fn set(name: []const u8) !void {
        try input.keymap.setLayout(name);
    }

    // nil for the system layout
    fn get() ?[]const u8 {
        return input.keymap.currentLayout();
    }

    fn reset() !void {
        try input.keymap.setLayout(null);
    }
};

// until reset or the next config reload
const rebinds = struct {
    pub const functions = .{
        .{ "set", &set },
        .{ "get", &get },
        .{ "reset", reset },
    };

    // replaces every rebind, {} for none
    fn set(state: *lua.State) callconv(.c) c_int {
        if (lua.lua_type(state, 1) != lua.LUA_TTABLE) lua.raise(state, "zyringe.keys.rebinds.set: argument 1 should be a table, got {s}", .{lua.typeName(state, 1)});
        var list: [rebinds_module.max_override]rebinds_module.Rebind = undefined;
        var count: usize = 0;
        lua.lua_pushnil(state);
        while (lua.lua_next(state, 1) != 0) : (lua.pop(state, 1)) {
            if (count == list.len) lua.raise(state, "zyringe.keys.rebinds.set: more than {d} rebinds", .{list.len});
            var bad_name: []const u8 = "";
            list[count] = rebinds_module.read(state, &bad_name) catch |err| switch (err) {
                error.NotAName => lua.raise(state, "zyringe.keys.rebinds.set: expected key names, got {s}", .{bad_name}),
                error.UnknownKey => lua.raise(state, "zyringe.keys.rebinds.set: unknown key \"{s}\"", .{bad_name}),
            };
            count += 1;
        }
        rebinds_module.setOverride(list[0..count]);
        return 0;
    }

    // { from = to, ... }
    fn get(state: *lua.State) callconv(.c) c_int {
        const list = rebinds_module.current();
        lua.lua_createtable(state, 0, @intCast(list.len));
        for (list) |rebind| {
            var from_buffer: [16]u8 = undefined;
            var to_buffer: [16]u8 = undefined;
            const from = input.bind.name(rebind.from, &from_buffer);
            const to = input.bind.name(rebind.to, &to_buffer);
            lua.lua_pushlstring(state, from.ptr, from.len);
            lua.lua_pushlstring(state, to.ptr, to.len);
            lua.lua_settable(state, -3);
        }
        return 1;
    }

    fn reset() void {
        rebinds_module.setOverride(null);
    }
};
