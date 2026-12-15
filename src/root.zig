//! Runtime CPU feature detection and per-level function dispatch for Zig.
//!
//! `detect()` reads CPUID and XCR0 once and publishes a feature set. A
//! `Level` says which CPU model an object is compiled for and which features
//! a host must have to run it. `addVariants` and `addResolved` in build.zig
//! compile the objects and generate the resolved module.

const level = @import("level.zig");
const x86 = @import("x86.zig");

/// A CPU level: its symbol id, compile model, extra features, and runtime
/// requirements. See `level.Level`.
pub const Level = level.Level;
/// The symbol name a level object exports for a function.
pub const symbol = level.symbol;
/// The standard x86-64 psABI levels, best first.
pub const x86_64 = level.x86_64;
/// The standard x86-64 psABI levels, best first.
pub const x86_64_levels = level.x86_64_levels;
/// Reads CPUID and XCR0 once and returns the cached feature set. Safe to
/// call from any thread; one thread initializes while the others wait.
pub const detect = x86.detect;
/// Reads CPUID and XCR0 and returns a fresh feature set, bypassing the cache.
pub const detectUncached = x86.detectUncached;
/// The pending CPU facts and the operations a caller can ask of them.
/// See `x86.Info`.
pub const Info = x86.Info;
/// The CPU vendor detected from CPUID.
pub const Vendor = x86.Vendor;

/// Stores the symbol `build.zig` exported for `name` in `chosen`'s object
/// into `slot`. The generated module calls it once, from an init array.
/// `levels` must be the same list that compiled the objects.
pub fn install(
    comptime F: type,
    slot: *F,
    comptime levels: []const Level,
    comptime prefix: []const u8,
    comptime name: []const u8,
    chosen: Level,
) void {
    inline for (levels) |level_| {
        if (level_.eql(chosen)) {
            slot.* = @extern(F, .{
                .name = symbol(level_.id, prefix, name),
                .visibility = .hidden,
            });
            return;
        }
    }
}

/// Returns the symbol `build.zig` exported for `name` in `chosen`'s object.
/// `chosen` must be an entry of `levels`.
pub fn resolve(
    comptime F: type,
    comptime levels: []const Level,
    comptime prefix: []const u8,
    comptime name: []const u8,
    chosen: Level,
) F {
    inline for (levels) |level_| {
        if (level_.eql(chosen)) {
            return @extern(F, .{
                .name = symbol(level_.id, prefix, name),
                .visibility = .hidden,
            });
        }
    }
    @panic("arch.resolve: chosen level is not in levels");
}

test {
    _ = @import("level.zig");
    _ = @import("x86.zig");
}
