const resolution = @import("resolution.zig");
const log = @import("../main.zig").log;

pub const Size = struct { w: c_int = 0, h: c_int = 0 };
pub const SizeFn = *const fn (?*anyopaque, ?*c_int, ?*c_int) callconv(.c) void;
pub const SizeCb = *const fn (?*anyopaque, c_int, c_int) callconv(.c) void;
pub const SetSizeCbFn = *const fn (?*anyopaque, ?SizeCb) callconv(.c) ?SizeCb;

pub var real_get_fb_size: ?SizeFn = null;
pub var real_get_win_size: ?SizeFn = null;
pub var real_set_fb_cb: ?SetSizeCbFn = null;
pub var real_set_win_cb: ?SetSizeCbFn = null;

var game_fb_cb: ?SizeCb = null;
var game_win_cb: ?SizeCb = null;

var res: ?Size = null;
var pending: ?Size = null;

pub fn realFbSize(window: ?*anyopaque) Size {
    return query(real_get_fb_size, window);
}

pub fn realWinSize(window: ?*anyopaque) Size {
    return query(real_get_win_size, window);
}

pub fn gameWinSize(window: ?*anyopaque) Size {
    return if (res) |r| fakeWinSize(window, r) else realWinSize(window);
}

pub fn gameFbSize(window: ?*anyopaque) Size {
    return res orelse realFbSize(window);
}

pub fn getFramebufferSize(window: ?*anyopaque, w: ?*c_int, h: ?*c_int) callconv(.c) void {
    write(gameFbSize(window), w, h);
}

pub fn getWindowSize(window: ?*anyopaque, w: ?*c_int, h: ?*c_int) callconv(.c) void {
    write(gameWinSize(window), w, h);
}

pub fn setFramebufferSizeCallback(window: ?*anyopaque, cb: ?SizeCb) callconv(.c) ?SizeCb {
    const prev = game_fb_cb;
    game_fb_cb = cb;
    if (real_set_fb_cb) |f| _ = f(window, &fbCallback);
    return prev;
}

pub fn setWindowSizeCallback(window: ?*anyopaque, cb: ?SizeCb) callconv(.c) ?SizeCb {
    const prev = game_win_cb;
    game_win_cb = cb;
    if (real_set_win_cb) |f| _ = f(window, &winCallback);
    return prev;
}

// applied between frames
pub fn forceResolution(w: c_int, h: c_int) void {
    pending = .{ .w = w, .h = h };
}

pub fn resetResolution() void {
    pending = .{};
}

pub fn toggleResolution(w: c_int, h: c_int) void {
    const same = if (targetResolution()) |r| r.w == w and r.h == h else false;
    if (same) resetResolution() else forceResolution(w, h);
}

// change waits for next frame, null when not forced
pub fn targetResolution() ?Size {
    const p = pending orelse return res;
    return if (p.w == 0 and p.h == 0) null else p;
}

pub fn applyPending(window: ?*anyopaque) void {
    const p = pending orelse return;
    pending = null;
    resolution.set(p.w, p.h) catch |err| {
        log("can't set resolution {d}x{d}: {s}", .{ p.w, p.h, @errorName(err) });
        return;
    };
    res = if (p.w == 0 and p.h == 0) null else p;
    log("resolution {d}x{d}", .{ p.w, p.h });

    const win = gameWinSize(window);
    const fb = gameFbSize(window);
    if (game_win_cb) |cb| cb(window, win.w, win.h);
    if (game_fb_cb) |cb| cb(window, fb.w, fb.h);
}

pub fn cursorOffset(window: ?*anyopaque) [2]f64 {
    if (res == null) return .{ 0, 0 };
    const real = realWinSize(window);
    const game = gameWinSize(window);
    return .{
        @floatFromInt(@divTrunc(real.w - game.w, 2)),
        @floatFromInt(@divTrunc(real.h - game.h, 2)),
    };
}

fn query(f: ?SizeFn, window: ?*anyopaque) Size {
    var s: Size = .{};
    if (f) |get| get(window, &s.w, &s.h);
    return s;
}

// screen units, not pixels
fn fakeWinSize(window: ?*anyopaque, r: Size) Size {
    const fb = realFbSize(window);
    const win = realWinSize(window);
    if (fb.w == 0 or fb.h == 0) return r;
    return .{ .w = @divTrunc(r.w * win.w, fb.w), .h = @divTrunc(r.h * win.h, fb.h) };
}

fn write(s: Size, w: ?*c_int, h: ?*c_int) void {
    if (w) |p| p.* = s.w;
    if (h) |p| p.* = s.h;
}

// real resizes are hidden from the game during forced resize
fn fbCallback(window: ?*anyopaque, w: c_int, h: c_int) callconv(.c) void {
    if (res != null) return;
    if (game_fb_cb) |cb| cb(window, w, h);
}

fn winCallback(window: ?*anyopaque, w: c_int, h: c_int) callconv(.c) void {
    if (res != null) return;
    if (game_win_cb) |cb| cb(window, w, h);
}
