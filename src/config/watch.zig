const std = @import("std");
const linux = std.os.linux;
const log = @import("../main.zig").log;

extern "c" fn readdir(dir: *std.c.DIR) ?*std.c.dirent;
extern "c" fn closedir(dir: *std.c.DIR) c_int;

const events = linux.IN.CLOSE_WRITE | linux.IN.MOVED_TO | linux.IN.MOVED_FROM | linux.IN.CREATE | linux.IN.DELETE;
const quiet_ms = 100;
const DT_DIR = 4;

var fd: c_int = -1;
var changed_at: ?i64 = null;

pub fn start(dir: [:0]const u8) void {
    fd = std.c.inotify_init1(linux.IN.NONBLOCK | linux.IN.CLOEXEC);
    if (fd < 0) {
        log("config: can't watch for changes", .{});
        return;
    }
    watchTree(dir, 0);
}

// once per frame
pub fn changed(dir: [:0]const u8) bool {
    if (fd < 0) return false;
    var buf: [4096]u8 align(@alignOf(linux.inotify_event)) = undefined;
    while (true) {
        const n = std.c.read(fd, &buf, buf.len);
        if (n <= 0) break;
        var i: usize = 0;
        while (i + @sizeOf(linux.inotify_event) <= n) {
            const ev: *const linux.inotify_event = @ptrCast(@alignCast(&buf[i]));
            const start_name = i + @sizeOf(linux.inotify_event);
            const name = std.mem.sliceTo(buf[start_name..][0..ev.len], 0);
            if (relevant(ev.mask, name)) changed_at = now();
            i = start_name + ev.len;
        }
    }
    const t = changed_at orelse return false;
    if (now() - t < quiet_ms) return false;
    changed_at = null;
    // pick up new folders
    watchTree(dir, 0);
    return true;
}

fn relevant(mask: u32, name: []const u8) bool {
    if (mask & linux.IN.Q_OVERFLOW != 0) return true;
    // editor lock files like emacs's .#config.lua
    if (name.len == 0 or name[0] == '.') return false;
    if (mask & linux.IN.ISDIR != 0) return true;
    return std.mem.endsWith(u8, name, ".lua");
}

// inotify only watches one level - force watching subfolders
fn watchTree(path: [:0]const u8, depth: usize) void {
    if (std.c.inotify_add_watch(fd, path, events | linux.IN.ONLYDIR) < 0) return;
    if (depth >= 8) return;
    const d = std.c.opendir(path) orelse return;
    defer _ = closedir(d);
    while (readdir(d)) |entry| {
        if (entry.type != DT_DIR) continue;
        const name = std.mem.sliceTo(&entry.name, 0);
        if (name[0] == '.') continue;
        var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const child = std.fmt.bufPrintSentinel(&buf, "{s}/{s}", .{ path, name }, 0) catch continue;
        watchTree(child, depth + 1);
    }
}

fn now() i64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * 1000 + @divTrunc(@as(i64, ts.nsec), 1_000_000);
}
