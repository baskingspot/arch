//! The CPU levels this package builds and selects, shared by build.zig and
//! runtime code. A level is an x86-64 psABI name plus the features LLVM may
//! use when it compiles for that level.

const std = @import("std");
const x86 = std.Target.x86;

pub const Level = enum { baseline, v2, v3, v4 };

/// Every x86-64 level, best first. A selector walks this in order.
pub const x86_64_levels = [_]Level{ .v4, .v3, .v2, .baseline };

const v2_features: []const x86.Feature = &.{
    .sse3, .ssse3, .sse4_1, .sse4_2, .popcnt,
    .cx16, .sahf,
};
const v3_features: []const x86.Feature = &.{
    .sse3,  .ssse3, .sse4_1, .sse4_2, .popcnt,
    .cx16,  .sahf,  .avx,    .avx2,   .bmi,
    .bmi2,  .f16c,  .fma,    .lzcnt,  .movbe,
    .xsave,
};
const v4_features: []const x86.Feature = &.{
    .sse3,     .ssse3,   .sse4_1,   .sse4_2,   .popcnt,
    .cx16,     .sahf,    .avx,      .avx2,     .bmi,
    .bmi2,     .f16c,    .fma,      .lzcnt,    .movbe,
    .xsave,    .avx512f, .avx512bw, .avx512cd, .avx512dq,
    .avx512vl,
};

/// The CPU model to compile a level's object for.
pub fn model(level: Level) *const std.Target.Cpu.Model {
    return switch (level) {
        .baseline => &x86.cpu.x86_64,
        .v2 => &x86.cpu.x86_64_v2,
        .v3 => &x86.cpu.x86_64_v3,
        .v4 => &x86.cpu.x86_64_v4,
    };
}

/// The features a host must have for the level's object to run.
pub fn need(level: Level) []const x86.Feature {
    return switch (level) {
        .baseline => &.{},
        .v2 => v2_features,
        .v3 => v3_features,
        .v4 => v4_features,
    };
}

pub fn name(level: Level) []const u8 {
    return @tagName(level);
}

/// The symbol a level's object exports for `name`.
pub fn symbol(
    comptime level: Level,
    comptime prefix: []const u8,
    comptime name_: []const u8,
) [:0]const u8 {
    return prefix ++ "_" ++ @tagName(level) ++ "_" ++ name_;
}

test "levels are ordered best first" {
    try std.testing.expectEqual(Level.v4, x86_64_levels[0]);
    try std.testing.expectEqual(Level.baseline, x86_64_levels[x86_64_levels.len - 1]);
}

test "a level needs what it was compiled for" {
    try std.testing.expect(need(.v3).len > need(.v2).len);
    try std.testing.expectEqualStrings("v3", name(.v3));
    try std.testing.expectEqualStrings("p_v3_sum", symbol(.v3, "p", "sum"));
}
