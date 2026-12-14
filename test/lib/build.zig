const std = @import("std");

const arch = @import("arch");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dep = b.dependency("arch", .{});

    _ = arch.addResolved(b, dep, .{
        .name = "fast",
        .target = target,
        .optimize = optimize,
        .source = b.path("src/kernel.zig"),
        .api = b.path("src/api.zig"),
        .names = &.{"sum"},
        .levels = &arch.x86_64_levels,
        .prefix = "proto",
    });
}
