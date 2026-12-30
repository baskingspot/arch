const std = @import("std");
const x86 = std.Target.x86;

const arch = @import("arch");

// A library may add its own levels. utf's top tier is v4 plus these
// extensions; writing one here proves the helper carries `add` and `need`
// through to every variant object and to the generated selector.
const v4_ext = [_]x86.Feature{
    .avx512vbmi,
    .avx512vbmi2,
    .avx512bitalg,
    .avx512vpopcntdq,
    .gfni,
};
const v4_ext_need = arch.x86_64.v4.need ++ v4_ext;
const x86_levels = [_]arch.x86_64.Level{
    .{
        .id = "v4-ext",
        .model = &x86.cpu.x86_64_v4,
        .add = &v4_ext,
        .need = v4_ext_need,
    },
    arch.x86_64.v4,
    arch.x86_64.v3,
    arch.x86_64.v2,
    arch.x86_64.baseline,
};

// SHA-NI is not part of x86-64-v3 or implied by AES. Keeping it in `need`
// exercises a target that satisfies the level's model but misses its gate.
const x86_sha_features = [_]x86.Feature{.sha};
const x86_sha_need = arch.x86_64.v3.need ++ x86_sha_features;
const x86_sha_levels = [_]arch.x86_64.Level{
    .{
        .id = "v3-sha",
        .model = &x86.cpu.x86_64_v3,
        .add = &x86_sha_features,
        .need = x86_sha_need,
    },
    arch.x86_64.baseline,
};

const aarch64_sha_levels = [_]arch.aarch64.Level{
    .{
        .id = "sha2",
        .model = &std.Target.aarch64.cpu.generic,
        .add = &.{.sha2},
        .need = &.{ .neon, .sha2 },
        .min_sve_bytes = 0,
    },
    arch.aarch64.baseline,
};

fn add(
    b: *std.Build,
    dep: *std.Build.Dependency,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
    comptime levels: anytype,
    force_runtime: bool,
) void {
    _ = arch.addResolved(b, dep, .{
        .name = "fast",
        .target = target,
        .optimize = optimize,
        .source = b.path("src/kernel.zig"),
        .api = b.path("src/api.zig"),
        .names = &.{ "sum", "tag" },
        .dispatch = if (force_runtime) arch.Dispatch.runtime else .auto,
        .levels = levels,
        .prefix = "proto",
    });
    // Separate kernel/api copies keep the three generated modules from
    // sharing a root file when they compile directly on non-dispatch targets.
    // Second copy without an explicit prefix: the derived prefix must keep
    // the two generated symbol tables from colliding in one link.
    _ = arch.addResolved(b, dep, .{
        .name = "fast2",
        .target = target,
        .optimize = optimize,
        .source = b.path("src/kernel2.zig"),
        .api = b.path("src/api2.zig"),
        .names = &.{ "sum", "tag" },
        .dispatch = if (force_runtime) arch.Dispatch.runtime else .auto,
        .levels = levels,
    });
    // No constructor: the caller exercises the fallback before init().
    _ = arch.addResolved(b, dep, .{
        .name = "fast3",
        .target = target,
        .optimize = optimize,
        .source = b.path("src/kernel3.zig"),
        .api = b.path("src/api3.zig"),
        .names = &.{ "sum", "tag" },
        .dispatch = if (force_runtime) arch.Dispatch.runtime else .auto,
        .levels = levels,
        .auto_init = false,
    });
    // Word ABI: a slice-taking, struct-returning kernel, and a manual init so
    // the fixture can check the fallback before init and the selected tier
    // after.
    const types_mod = b.createModule(.{
        .root_source_file = b.path("src/types.zig"),
        .target = target,
        .optimize = optimize,
    });
    const word_imports = [_]std.Build.Module.Import{
        .{ .name = "types", .module = types_mod },
        .{ .name = "arch", .module = dep.module("arch") },
    };
    _ = arch.addResolved(b, dep, .{
        .name = "word",
        .target = target,
        .optimize = optimize,
        .source = b.path("src/word_kernel.zig"),
        .api = b.path("src/word_api.zig"),
        .names = &.{ "summarize", "tier" },
        .dispatch = if (force_runtime) arch.Dispatch.runtime else .auto,
        .levels = levels,
        .prefix = "word",
        .imports = &word_imports,
        .auto_init = false,
    });
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const dep = b.dependency("arch", .{ .target = target, .optimize = optimize });
    const force_runtime = b.option(bool, "force_runtime", "test: force runtime dispatch") orelse
        false;
    const sha_levels = b.option(bool, "sha_levels", "test: use the SHA-256 levels") orelse false;

    if (target.result.cpu.arch == .aarch64) {
        const wide: arch.aarch64.Level = .{
            .id = "sve2-wide",
            .model = &std.Target.aarch64.cpu.generic,
            .add = &.{.sve2},
            .need = &.{ .sve, .sve2 },
            .min_sve_bytes = 32,
        };
        const arm_levels = [_]arch.aarch64.Level{
            wide,
            arch.aarch64.sve2,
            arch.aarch64.sve,
            arch.aarch64.crypto,
            arch.aarch64.baseline,
        };
        if (sha_levels) {
            add(b, dep, target, optimize, &aarch64_sha_levels, force_runtime);
        } else {
            add(b, dep, target, optimize, &arm_levels, force_runtime);
        }
    } else {
        if (sha_levels) {
            add(b, dep, target, optimize, &x86_sha_levels, force_runtime);
        } else {
            add(b, dep, target, optimize, &x86_levels, force_runtime);
        }
    }
}
