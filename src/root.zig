//! Runtime CPU feature detection and per-level function dispatch for Zig.

const std = @import("std");

const level = @import("level.zig");
const x86 = @import("x86.zig");

pub const Level = level.Level;
pub const x86_64_levels = level.x86_64_levels;
pub const detect = x86.detect;
pub const detectUncached = x86.detectUncached;
pub const Info = x86.Info;

/// The best level in `levels` the host can run, or null when it can run none.
pub fn select(info: Info, levels: []const Level) ?Level {
    for (levels) |level_| {
        if (hasAll(info, level.need(level_))) return level_;
    }
    return null;
}

fn hasAll(info: Info, features: []const std.Target.x86.Feature) bool {
    for (features) |feature| {
        if (!info.features.isEnabled(@intCast(@backingInt(feature)))) return false;
    }
    return true;
}

/// Stores the symbol `build.zig` exported for `name` in `chosen`'s object
/// into `slot`. The generated module calls it once, from an init array.
pub fn install(
    comptime F: type,
    slot: *F,
    comptime levels: []const Level,
    comptime prefix: []const u8,
    comptime name: []const u8,
    chosen: Level,
) void {
    inline for (levels) |level_| {
        if (level_ == chosen) {
            slot.* = @extern(F, .{
                .name = level.symbol(level_, prefix, name),
                .visibility = .hidden,
            });
            return;
        }
    }
}

/// The symbol `build.zig` exported for `name` in `chosen`'s object.
pub fn resolve(
    comptime F: type,
    comptime levels: []const Level,
    comptime prefix: []const u8,
    comptime name: []const u8,
    chosen: Level,
) F {
    inline for (levels) |level_| {
        if (level_ == chosen) {
            return @extern(F, .{
                .name = level.symbol(level_, prefix, name),
                .visibility = .hidden,
            });
        }
    }
    unreachable;
}

test {
    _ = @import("level.zig");
    _ = @import("x86.zig");
}
