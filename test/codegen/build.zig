const std = @import("std");
const Io = std.Io;

const arch = @import("arch");

fn install(
    b: *std.Build,
    write_files: *std.Build.Step.WriteFile,
    levels: anytype,
    objects: []const *std.Build.Step.Compile,
    is_arm: bool,
) void {
    var manifest: Io.Writer.Allocating = .init(b.allocator);
    const w = &manifest.writer;
    w.print("arch {s}\n", .{if (is_arm) "aarch64" else "x86_64"}) catch @panic("OOM");
    for (levels, objects) |lvl, obj| {
        const name = b.fmt("obj/{s}.o", .{lvl.id});
        const install_obj = b.addInstallFile(obj.getEmittedBin(), name);
        b.getInstallStep().dependOn(&install_obj.step);
        w.print("{s}", .{name}) catch @panic("OOM");
        for (lvl.need) |feature| {
            w.print(" {s}", .{@tagName(feature)}) catch @panic("OOM");
        }
        w.writeAll("\n") catch @panic("OOM");
    }
    const manifest_path = write_files.add("manifest.txt", manifest.written());
    const install_manifest = b.addInstallFile(manifest_path, "manifest.txt");
    b.getInstallStep().dependOn(&install_manifest.step);
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const bad = b.option(bool, "bad", "build a mismatched level") orelse false;
    const dep = b.dependency("arch", .{ .target = target, .optimize = optimize });

    const is_arm = target.result.cpu.arch == .aarch64;
    const levels_x86 = [_]arch.x86_64.Level{
        arch.x86_64.v4,
        arch.x86_64.v3,
        arch.x86_64.v2,
        arch.x86_64.baseline,
    };
    const bad_x86 = [_]arch.x86_64.Level{.{
        .id = "bad-v3",
        .model = &std.Target.x86.cpu.x86_64_v3,
        .add = &.{},
        .need = &.{},
    }};
    const levels_aarch64 = [_]arch.aarch64.Level{
        arch.aarch64.sve2,
        arch.aarch64.sve,
        arch.aarch64.crypto,
        arch.aarch64.baseline,
    };
    const bad_aarch64 = [_]arch.aarch64.Level{.{
        .id = "bad-crypto",
        .model = &std.Target.aarch64.cpu.generic,
        .add = &.{.aes},
        .need = &.{},
        .min_sve_bytes = 0,
    }};

    const module = b.addModule("codegen", .{
        .root_source_file = b.path("src/kernel.zig"),
        .target = target,
        .optimize = optimize,
    });
    const write_files = b.addWriteFiles();
    const objects = if (is_arm)
        arch.addVariants(b, dep, module, .{
            .source = b.path("src/kernel.zig"),
            .levels = if (bad) &bad_aarch64 else &levels_aarch64,
            .prefix = "codegen",
            .api = b.path("src/api.zig"),
            .names = &.{"probe"},
        })
    else
        arch.addVariants(b, dep, module, .{
            .source = b.path("src/kernel.zig"),
            .levels = if (bad) &bad_x86 else &levels_x86,
            .prefix = "codegen",
            .api = b.path("src/api.zig"),
            .names = &.{"probe"},
        });

    if (is_arm) {
        if (bad) {
            install(b, write_files, bad_aarch64[0..], objects, true);
        } else {
            install(b, write_files, levels_aarch64[0..], objects, true);
        }
    } else {
        if (bad) {
            install(b, write_files, bad_x86[0..], objects, false);
        } else {
            install(b, write_files, levels_x86[0..], objects, false);
        }
    }
}
