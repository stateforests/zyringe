const std = @import("std");
const linux = std.os.linux;
const main = @import("main.zig");
const log = std.log.scoped(.game);

// written by the state output mod into the .minecraft folder, the game's working directory
const file_name = "wpstateout.txt";

pub const Screen = enum { title, waiting, wall, generating, previewing, inworld };
pub const World = enum { unpaused, paused, menu };
pub const Detail = union(enum) { none, percent: f64, world: World };
pub const State = struct { screen: Screen = .title, detail: Detail = .none };

// the latest state and when it changed, on the same clock as zyringe.sys.time
pub const Snapshot = struct { state: State = .{}, changed_at: f64 = 0 };

// written by the watching thread, read by the game's
var latest: Snapshot = .{};
var lock = std.atomic.Value(bool).init(false);

pub fn state() Snapshot {
    acquire();
    defer release();
    return latest;
}

pub fn start() void {
    const thread = std.Thread.spawn(.{ .stack_size = 1 << 20 }, watch, .{}) catch |err| {
        log.warn("can't watch {s}, {s}", .{ file_name, @errorName(err) });
        return;
    };
    thread.detach();
}

// sleeps until the mod writes, so a change is seen the moment it happens instead of next frame
fn watch() void {
    const inotify = std.c.inotify_init1(linux.IN.CLOEXEC);
    if (inotify < 0) {
        log.warn("can't watch {s}", .{file_name});
        return;
    }
    // the mod can create or replace the file after we start
    _ = std.c.inotify_add_watch(inotify, ".", linux.IN.CREATE | linux.IN.MOVED_TO | linux.IN.ONLYDIR);
    var file: c_int = -1;
    var file_watch = open(inotify, &file);
    if (file < 0) log.info("no {s} yet, is the state output mod installed?", .{file_name});

    var buffer: [1024]u8 align(@alignOf(linux.inotify_event)) = undefined;
    while (true) {
        const length = std.c.read(inotify, &buffer, buffer.len);
        if (length < 0) {
            if (std.posix.errno(length) == .INTR) continue;
            log.warn("stopped watching {s}", .{file_name});
            return;
        }
        var modified = false;
        var offset: usize = 0;
        while (offset + @sizeOf(linux.inotify_event) <= length) {
            const event: *const linux.inotify_event = @ptrCast(@alignCast(&buffer[offset]));
            const name_start = offset + @sizeOf(linux.inotify_event);
            const name = std.mem.sliceTo(buffer[name_start..][0..event.len], 0);
            if (event.wd == file_watch) {
                modified = true;
            } else if (std.mem.eql(u8, name, file_name)) {
                file_watch = open(inotify, &file);
            }
            offset = name_start + event.len;
        }
        if (modified) read(file);
    }
}

// returns the file's watch
fn open(inotify: c_int, file: *c_int) c_int {
    if (file.* >= 0) _ = std.c.close(file.*);
    file.* = std.c.open(file_name, .{ .ACCMODE = .RDONLY, .CLOEXEC = true });
    if (file.* < 0) return -1;
    const file_watch = std.c.inotify_add_watch(inotify, file_name, linux.IN.MODIFY | linux.IN.CLOSE_WRITE);
    read(file.*);
    return file_watch;
}

// the mod rewrites the file in place, so read it from the start each time
fn read(file: c_int) void {
    var buffer: [32]u8 = undefined;
    const length = std.c.pread(file, &buffer, buffer.len, 0);
    if (length <= 0) return;
    const now = main.milliseconds();
    // a half written file doesn't parse, the next write fixes it
    const next = parse(buffer[0..@intCast(length)]) orelse return;
    acquire();
    defer release();
    if (std.meta.eql(next, latest.state)) return;
    latest = .{ .state = next, .changed_at = now };
}

fn acquire() void {
    while (lock.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
}

fn release() void {
    lock.store(false, .release);
}

// "title", "wall", "generating,45", "inworld,unpaused", ...
pub fn parse(text: []const u8) ?State {
    var parts = std.mem.splitScalar(u8, std.mem.trimEnd(u8, text, " \r\n"), ',');
    const screen = std.meta.stringToEnum(Screen, parts.first()) orelse return null;
    const rest = parts.rest();
    return switch (screen) {
        .title, .waiting, .wall => .{ .screen = screen },
        .generating, .previewing => .{ .screen = screen, .detail = .{ .percent = percent(rest) orelse return null } },
        .inworld => .{ .screen = screen, .detail = .{ .world = world(rest) orelse return null } },
    };
}

fn percent(text: []const u8) ?f64 {
    var digits: usize = 0;
    while (digits < @min(text.len, 3) and std.ascii.isDigit(text[digits])) digits += 1;
    const value = std.fmt.parseInt(u8, text[0..digits], 10) catch return null;
    return @floatFromInt(@min(value, 100));
}

fn world(text: []const u8) ?World {
    if (std.mem.startsWith(u8, text, "unpaused")) return .unpaused;
    if (std.mem.startsWith(u8, text, "paused")) return .paused;
    if (std.mem.startsWith(u8, text, "gamescreenopen")) return .menu;
    return null;
}
