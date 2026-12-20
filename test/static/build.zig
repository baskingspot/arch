const std = @import("std");

const arch = @import("arch");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dep = b.dependency("arch", .{ .target = target, .optimize = optimize });
    const is_arm = target.result.cpu.arch == .aarch64;
    const fast = if (is_arm)
        arch.addResolved(b, dep, .{
            .name = "fast",
            .target = target,
            .optimize = optimize,
            .source = b.path("src/kernel.zig"),
            .api = b.path("src/api.zig"),
            .names = &.{ "sum", "tag" },
            .levels = &arch.aarch64.levels,
            .prefix = "static_fast",
        })
    else
        arch.addResolved(b, dep, .{
            .name = "fast",
            .target = target,
            .optimize = optimize,
            .source = b.path("src/kernel.zig"),
            .api = b.path("src/api.zig"),
            .names = &.{ "sum", "tag" },
            .levels = &arch.x86_64_levels,
            .prefix = "static_fast",
        });
    const lib_mod = b.createModule(.{
        .root_source_file = b.path("src/lib.zig"),
        .target = target,
        .optimize = optimize,
    });
    lib_mod.addImport("fast", fast);
    const lib = b.addLibrary(.{
        .name = "fastlib",
        .root_module = lib_mod,
        .linkage = .static,
    });
    b.installArtifact(lib);
    const exe = b.addExecutable(.{
        .name = "static-app",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.root_module.linkLibrary(lib);
    if (target.result.ofmt == .elf or target.result.ofmt == .coff) exe.link_gc_sections = true;
    if (target.result.ofmt == .elf) exe.root_module.addAssemblyFile(b.path("src/preinit.S"));
    b.installArtifact(exe);
}
