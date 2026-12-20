const builtin = @import("builtin");

const arch = @import("arch");
const types = @import("types");

/// A slice-taking kernel that returns a struct. The body is the same in every
/// level; only `tier` changes with the compiled CPU.
pub fn summarize(bytes: []const u8) types.Summary {
    return arch.word.unpack(types.Summary, packedSummary(bytes));
}

noinline fn packedSummary(bytes: []const u8) arch.word.Packed(types.Summary) {
    return arch.word.pack(summarizeImpl(bytes));
}

fn summarizeImpl(bytes: []const u8) types.Summary {
    var total: u64 = 0;
    for (bytes) |b| total += b;
    return .{ .tier = tier(), .total = total };
}

/// Reports which compiled level this object is: 4 is the top tier, 1 the
/// fallback. Main compares it with the selected level id.
pub fn tier() u32 {
    if (comptime builtin.cpu.arch == .x86_64) {
        if (builtin.cpu.has(.x86, .avx512bw)) return 4;
        if (builtin.cpu.has(.x86, .avx2)) return 3;
        if (builtin.cpu.has(.x86, .sse4_2)) return 2;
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
