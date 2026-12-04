const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{ .preferred_optimize_mode = .ReleaseFast });

    const lib = b.addLibrary(.{
        .name = "zyringe",
        .linkage = .dynamic,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            // note to self: never do ub checks in vendored c
            .sanitize_c = .off,
            // for luajit errors to unwind
            .unwind_tables = .async,
        }),
    });
    const zstbi = b.dependency("zstbi", .{ .target = target, .optimize = optimize }).module("root");
    // minecraft ships its own stb through lwjgl, so zyringe's copy stays hidden
    for (zstbi.link_objects.items) |object| switch (object) {
        .c_source_file => |file| file.flags = std.mem.concat(b.allocator, []const u8, &.{ file.flags, &.{"-fvisibility=hidden"} }) catch @panic("OOM"),
        else => {},
    };
    lib.root_module.addImport("zstbi", zstbi);
    b.installArtifact(lib);
}
