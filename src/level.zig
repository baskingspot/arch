//! The CPU levels a build compiles and a host selects. A level is data so
//! that a library can add its own tiers, such as AVX-512 with the vector
//! extensions a kernel uses, or a tuned CPU model.

const std = @import("std");
const x86 = std.Target.x86;
const testing = std.testing;

pub const Level = struct {
    /// Identifier in symbol names and in `selected_level`. Letters, digits,
    /// underscores, and hyphens; non-empty.
    id: []const u8,
    /// The CPU model to compile this level's object for.
    model: *const std.Target.Cpu.Model,
    /// Features enabled beyond `model`.
    add: []const x86.Feature,
    /// Features a host must have for this level's object to run.
    need: []const x86.Feature,

    pub fn eql(self: Level, other: Level) bool {
        return std.mem.eql(u8, self.id, other.id);
    }
};

/// The symbols of a level's object have `<prefix>_<id>_<name>`.
pub fn symbol(
    comptime id: []const u8,
    comptime prefix: []const u8,
    comptime name_: []const u8,
) [:0]const u8 {
    return prefix ++ "_" ++ id ++ "_" ++ name_;
}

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

/// The x86-64 psABI levels. `levels` runs best first; the last entry is the
/// fallback that runs on every x86-64 host.
pub const x86_64 = struct {
    pub const v4: Level = .{
        .id = "v4",
        .model = &x86.cpu.x86_64_v4,
        .add = &.{},
        .need = v4_features,
    };
    pub const v3: Level = .{
        .id = "v3",
        .model = &x86.cpu.x86_64_v3,
        .add = &.{},
        .need = v3_features,
    };
    pub const v2: Level = .{
        .id = "v2",
        .model = &x86.cpu.x86_64_v2,
        .add = &.{},
        .need = v2_features,
    };
    pub const baseline: Level = .{
        .id = "baseline",
        .model = &x86.cpu.x86_64,
        .add = &.{},
        .need = &.{},
    };

    pub const levels = [_]Level{ v4, v3, v2, baseline };
};

/// The standard x86-64 levels, best first.
pub const x86_64_levels = x86_64.levels;

test "standard levels are ordered best first" {
    try testing.expectEqualStrings("v4", x86_64_levels[0].id);
    try testing.expectEqualStrings("baseline", x86_64_levels[x86_64_levels.len - 1].id);
}

test "a level carries the model and its runtime requirements" {
    try testing.expect(x86_64.v3.need.len > x86_64.v2.need.len);
    try testing.expect(x86_64.v4.need.len > x86_64.v3.need.len);
    try testing.expectEqualStrings("v3", x86_64.v3.id);
    try testing.expect(x86_64.v3.eql(x86_64.v3));
    try testing.expect(!x86_64.v3.eql(x86_64.v2));
}

test "symbol names carry the level id" {
    try testing.expectEqualStrings("p_v3_sum", symbol("v3", "p", "sum"));
}
