const std = @import("std");

const arch = @import("arch");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dep = b.dependency("arch", .{ .target = target, .optimize = optimize });

    const bad = arch.addResolved(b, dep, .{
        .name = "bad",
        .target = target,
        .optimize = optimize,
        .source = b.path("src/kernel.zig"),
        .api = b.path("src/api.zig"),
        .names = &.{"sum"},
        .levels = &arch.x86_64_levels,
        .prefix = "bad",
    });
    const exe = b.addExecutable(.{
        .name = "bad-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "bad", .module = bad }},
        }),
    });
    b.installArtifact(exe);
}
