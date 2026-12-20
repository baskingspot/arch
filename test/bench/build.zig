const std = @import("std");

const arch = @import("arch");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dep = b.dependency("arch", .{ .target = target, .optimize = optimize });

    const exe_mod = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    const exe = b.addExecutable(.{ .name = "arch-bench", .root_module = exe_mod });

    if (target.result.cpu.arch == .aarch64) {
        const fast = arch.addResolved(b, dep, .{
            .name = "fast",
            .target = target,
            .optimize = optimize,
            .source = b.path("src/kernel.zig"),
            .api = b.path("src/api.zig"),
            .names = &.{"addOne"},
            .levels = &arch.aarch64_levels,
            .prefix = "bench",
        });
        exe.root_module.addImport("fast", fast);
    } else {
        const fast = arch.addResolved(b, dep, .{
            .name = "fast",
            .target = target,
            .optimize = optimize,
            .source = b.path("src/kernel.zig"),
            .api = b.path("src/api.zig"),
            .names = &.{"addOne"},
            .levels = &arch.x86_64_levels,
            .prefix = "bench",
        });
        exe.root_module.addImport("fast", fast);
    }
    b.installArtifact(exe);
    b.step("run", "Run the dispatch benchmark").dependOn(&b.addRunArtifact(exe).step);
}
