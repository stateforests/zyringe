const std = @import("std");
const linux = std.os.linux;
const main = @import("../main.zig");
const log = std.log.scoped(.config);

extern "c" fn readdir(directory: *std.c.DIR) ?*std.c.dirent;
extern "c" fn closedir(directory: *std.c.DIR) c_int;

const watched_events = linux.IN.CLOSE_WRITE | linux.IN.MOVED_TO | linux.IN.MOVED_FROM | linux.IN.CREATE | linux.IN.DELETE;
// editors save in several steps, so wait for them to settle
const quiet_ms = 100;
const max_depth = 8;
const DT_DIR = 4;

var inotify: c_int = -1;
var changed_at: ?f64 = null;

pub fn start(directory: [:0]const u8) void {
    inotify = std.c.inotify_init1(linux.IN.NONBLOCK | linux.IN.CLOEXEC);
    if (inotify < 0) {
        log.warn("can't watch for changes", .{});
        return;
    }
    watchTree(directory, 0);
}

// once per frame
pub fn changed(directory: [:0]const u8) bool {
    if (inotify < 0) return false;
    var buffer: [4096]u8 align(@alignOf(linux.inotify_event)) = undefined;
    while (true) {
        const length = std.c.read(inotify, &buffer, buffer.len);
        if (length <= 0) break;
        var offset: usize = 0;
        while (offset + @sizeOf(linux.inotify_event) <= length) {
            const event: *const linux.inotify_event = @ptrCast(@alignCast(&buffer[offset]));
            const name_start = offset + @sizeOf(linux.inotify_event);
            const name = std.mem.sliceTo(buffer[name_start..][0..event.len], 0);
            if (relevant(event.mask, name)) changed_at = main.milliseconds();
            offset = name_start + event.len;
        }
    }
    const time = changed_at orelse return false;
    if (main.milliseconds() - time < quiet_ms) return false;
    changed_at = null;
    // picks up new folders
    watchTree(directory, 0);
    return true;
}

fn relevant(mask: u32, name: []const u8) bool {
    if (mask & linux.IN.Q_OVERFLOW != 0) return true;
    // editor lock files like emacs's .#config.lua
    if (name.len == 0 or name[0] == '.') return false;
    if (mask & linux.IN.ISDIR != 0) return true;
    return std.mem.endsWith(u8, name, ".lua");
}

// inotify only watches one level, so every folder gets its own watch
fn watchTree(path: [:0]const u8, depth: usize) void {
    if (std.c.inotify_add_watch(inotify, path, watched_events | linux.IN.ONLYDIR) < 0) return;
    if (depth >= max_depth) return;
    const directory = std.c.opendir(path) orelse return;
    defer _ = closedir(directory);
    while (readdir(directory)) |entry| {
        if (entry.type != DT_DIR) continue;
        const name = std.mem.sliceTo(&entry.name, 0);
        if (name[0] == '.') continue;
        var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const child = std.fmt.bufPrintSentinel(&buffer, "{s}/{s}", .{ path, name }, 0) catch continue;
        watchTree(child, depth + 1);
    }
}
