const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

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
    lib.root_module.addIncludePath(b.path("vendor"));
    lib.root_module.addCSourceFiles(.{
        .files = &.{"vendor/stb_image.c"},
        // minecraft ships its own stb through lwjgl, keep this one hidden
        .flags = &.{"-fvisibility=hidden"},
    });
    b.installArtifact(lib);
}
