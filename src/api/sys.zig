const std = @import("std");

pub const functions = .{
    .{ "time", time },
    .{ "exec", exec },
};

extern "c" fn posix_spawn(
    pid: *std.c.pid_t,
    path: [*:0]const u8,
    file_actions: ?*const anyopaque,
    attrp: ?*const anyopaque,
    argv: [*:null]const ?[*:0]const u8,
    envp: [*:null]const ?[*:0]const u8,
) c_int;

fn time() f64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(f64, @floatFromInt(ts.sec)) * 1000 + @as(f64, @floatFromInt(ts.nsec)) / 1_000_000;
}

// through sh
fn exec(cmd: []const u8) !void {
    var script_buf: [4096]u8 = undefined;
    const script = std.fmt.bufPrintSentinel(&script_buf, "(\n{s}\n) &", .{cmd}, 0) catch return error.@"command is too long";

    var preload_buf: [4096]u8 = undefined;
    var envp: [512:null]?[*:0]const u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (std.c.environ[i]) |entry| : (i += 1) {
        if (n == envp.len) return error.@"too many environment variables";
        const e = std.mem.span(entry);
        envp[n] = if (std.mem.startsWith(u8, e, "LD_PRELOAD=")) withoutZyringe(&preload_buf, e) orelse continue else e;
        n += 1;
    }
    envp[n] = null;

    const argv = [_:null]?[*:0]const u8{ "/bin/sh", "-c", script };
    var pid: std.c.pid_t = undefined;
    if (posix_spawn(&pid, "/bin/sh", null, null, &argv, &envp) != 0) return error.@"couldn't start /bin/sh";
    _ = std.c.waitpid(pid, null, 0);
}

fn withoutZyringe(buf: []u8, entry: [:0]const u8) ?[*:0]const u8 {
    var w: std.Io.Writer = .fixed(buf[0 .. buf.len - 1]);
    w.writeAll("LD_PRELOAD=") catch return null;
    var first = true;
    var libs = std.mem.tokenizeAny(u8, entry["LD_PRELOAD=".len..], ": ");
    while (libs.next()) |lib| {
        if (std.mem.indexOf(u8, std.fs.path.basename(lib), "zyringe") != null) continue;
        if (!first) w.writeByte(':') catch return null;
        w.writeAll(lib) catch return null;
        first = false;
    }
    if (first) return null;
    buf[w.end] = 0;
    return buf[0..w.end :0];
}
