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
const levels = [_]arch.Level{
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
        .levels = &levels,
        .prefix = "proto",
    });
}
