const std = @import("std");
const main = @import("../main.zig");

pub const functions = .{
    .{ "time", main.milliseconds },
    .{ "exec", exec },
};

extern "c" fn posix_spawn(
    pid: *std.c.pid_t,
    path: [*:0]const u8,
    file_actions: ?*const anyopaque,
    attributes: ?*const anyopaque,
    argv: [*:null]const ?[*:0]const u8,
    envp: [*:null]const ?[*:0]const u8,
) c_int;

// runs in the background through sh, without zyringe preloaded
fn exec(command: []const u8) !void {
    var script_buffer: [4096]u8 = undefined;
    const script = std.fmt.bufPrintSentinel(&script_buffer, "(\n{s}\n) &", .{command}, 0) catch return error.@"command is too long";

    var preload_buffer: [4096]u8 = undefined;
    var environment: [512:null]?[*:0]const u8 = undefined;
    var count: usize = 0;
    var index: usize = 0;
    while (std.c.environ[index]) |entry_pointer| : (index += 1) {
        if (count == environment.len) return error.@"too many environment variables";
        const entry = std.mem.span(entry_pointer);
        environment[count] = if (std.mem.startsWith(u8, entry, "LD_PRELOAD=")) withoutZyringe(&preload_buffer, entry) orelse continue else entry;
        count += 1;
    }
    environment[count] = null;

    const arguments = [_:null]?[*:0]const u8{ "/bin/sh", "-c", script };
    var pid: std.c.pid_t = undefined;
    if (posix_spawn(&pid, "/bin/sh", null, null, &arguments, &environment) != 0) return error.@"couldn't start /bin/sh";
    // sh exits right away since the script backgrounds itself
    _ = std.c.waitpid(pid, null, 0);
}

fn withoutZyringe(buffer: []u8, entry: [:0]const u8) ?[*:0]const u8 {
    var writer: std.Io.Writer = .fixed(buffer[0 .. buffer.len - 1]);
    writer.writeAll("LD_PRELOAD=") catch return null;
    var first = true;
    var libraries = std.mem.tokenizeAny(u8, entry["LD_PRELOAD=".len..], ": ");
    while (libraries.next()) |library| {
        if (std.mem.indexOf(u8, std.fs.path.basename(library), "zyringe") != null) continue;
        if (!first) writer.writeByte(':') catch return null;
        writer.writeAll(library) catch return null;
        first = false;
    }
    if (first) return null;
    buffer[writer.end] = 0;
    return buffer[0..writer.end :0];
}
