const std = @import("std");
const builtin = @import("builtin");

/// The widest vector this compilation may use. build.zig compiles this file
/// once per level, so `builtin.cpu` is the level's CPU in each object.
const Width = if (has(.avx512bw))
    64
else if (has(.avx2))
    32
else
    16;

fn has(comptime feature: std.Target.x86.Feature) bool {
    return builtin.cpu.arch == .x86_64 and builtin.cpu.has(.x86, feature);
}

/// The C-ABI boundary. The work stays in a Zig-convention function, which
/// can inline into this shim.
pub fn sum(bytes: [*]const u8, len: usize) callconv(.c) u64 {
    return sumImpl(bytes, len);
}

/// Reports which compiled level this object is: 4 is the top tier, 1 the
/// fallback. Main compares it with the selected level id.
pub fn tag() callconv(.c) u32 {
    if (comptime builtin.cpu.arch == .x86_64) {
        if (has(.avx512bw)) return 4;
        if (has(.avx2)) return 3;
        if (has(.sse4_2)) return 2;
        return 1;
    }
    if (comptime builtin.cpu.arch == .aarch64) {
        if (builtin.cpu.has(.aarch64, .sve2)) return 4;
        if (builtin.cpu.has(.aarch64, .sve)) return 3;
        if (builtin.cpu.has(.aarch64, .aes)) return 2;
        return 1;
    }
    return 0;
}

/// Sums `len` bytes. The body is the same source in every level; only the
/// vector width changes.
fn sumImpl(bytes: [*]const u8, len: usize) u64 {
    const V = @Vector(Width, u8);
    const Acc = @Vector(Width, u32);

    var acc: Acc = @splat(0);
    var i: usize = 0;
    while (i + Width <= len) : (i += Width) {
        const v: V = bytes[i..][0..Width].*;
        acc += @intCast(v);
    }

    var total: u64 = @reduce(.Add, acc);
    while (i < len) : (i += 1) total += bytes[i];
    return total;
}
