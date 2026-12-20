const types = @import("types");

/// The type-only manifest for the word-ABI fixture. A function type declares
/// a Zig-signature kernel; the generated module exposes a wrapper with the
/// same signature.
pub const summarize = fn ([]const u8) types.Summary;
pub const tier = fn () u32;
