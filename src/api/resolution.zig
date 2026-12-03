const window = @import("../render.zig").window;

pub const functions = .{
    .{ "set", set },
    .{ "get", get },
    .{ "reset", reset },
    .{ "toggle", toggle },
};

const max = 16384;

fn set(w: c_int, h: c_int) !void {
    try check(w, h);
    window.forceResolution(w, h);
}

// nil if game isn't resized
fn get() ?struct { c_int, c_int } {
    const r = window.targetResolution() orelse return null;
    return .{ r.w, r.h };
}

fn reset() void {
    window.resetResolution();
}

fn toggle(w: c_int, h: c_int) !void {
    try check(w, h);
    window.toggleResolution(w, h);
}

fn check(w: c_int, h: c_int) !void {
    if (w < 1 or h < 1 or w > max or h > max) return error.@"width and height must be between 1 and 16384";
}
