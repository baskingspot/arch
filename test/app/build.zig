const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const force_runtime = b.option(bool, "lib_force_runtime", "force lib runtime") orelse false;
    const sha_levels = b.option(bool, "lib_sha_levels", "use the lib SHA-256 levels") orelse false;
    const dep = b.dependency("lib", .{
        .target = target,
        .optimize = optimize,
        .force_runtime = force_runtime,
        .sha_levels = sha_levels,
    });

    const exe = b.addExecutable(.{
        .name = "arch-consumer",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });

    exe.root_module.addImport("fast", dep.module("fast"));
    exe.root_module.addImport("fast2", dep.module("fast2"));
    exe.root_module.addImport("fast3", dep.module("fast3"));
    exe.root_module.addImport("word", dep.module("word"));

    b.installArtifact(exe);
    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Run the prototype").dependOn(&run.step);
}
