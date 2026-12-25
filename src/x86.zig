//! Runtime x86-64 CPU facts. CPUID and XCR0 once, then a feature set in the
//! compiler's own representation so `std.Target.x86.featureSetHas` reads it.

const std = @import("std");
const Set = std.Target.Cpu.Feature.Set;
const x86 = std.Target.x86;
const testing = std.testing;
const builtin = @import("builtin");

const level = @import("level.zig");
const Level = level.x86_64.Level;
const x86_64_levels = level.x86_64_levels;
const once = @import("once.zig");

/// CPUID and XCR0 facts for the running CPU.
pub const Info = struct {
    /// The features detected from CPUID, with XCR0 gating applied.
    features: Set,
    /// The vendor from CPUID leaf 0.
    vendor: Vendor,
    /// The CPU family from CPUID leaf 1.
    family: u32,
    /// The CPU model from CPUID leaf 1.
    model: u32,

    pub const empty: Info = .{ .features = .empty, .vendor = .other, .family = 0, .model = 0 };

    /// Whether `feature` is present and usable. Reads the bits through a
    /// pointer so a Debug build does not copy the feature set into a call.
    pub fn has(self: *const Info, feature: x86.Feature) bool {
        const index: usize = @intCast(@backingInt(feature));
        const word = index / @bitSizeOf(usize);
        const bit_index: std.math.Log2Int(usize) = @intCast(index % @bitSizeOf(usize));
        return (self.features.ints[word] & (@as(usize, 1) << bit_index)) != 0;
    }

    /// Whether every feature in `features` is present and usable.
    pub fn hasAll(self: *const Info, features: []const x86.Feature) bool {
        for (features) |feature| {
            if (!self.has(feature)) return false;
        }
        return true;
    }

    /// The best level in `levels` the host can run, or null when it can run none.
    pub fn select(self: *const Info, levels: []const Level) ?Level {
        for (levels) |level_| {
            if (self.hasAll(level_.need)) return level_;
        }
        return null;
    }
};

/// The CPU vendor named by CPUID.
pub const Vendor = enum { intel, amd, other };

const Regs = struct {
    eax: u32 = 0,
    ebx: u32 = 0,
    ecx: u32 = 0,
    edx: u32 = 0,
};

/// The CPUID leaves and XCR0 bits detection reads. Kept as data so the
/// decoder runs on synthetic hosts in tests.
const Raw = struct {
    leaf0: Regs = .{},
    leaf1: Regs = .{},
    leaf7: Regs = .{},
    leaf7_1: Regs = .{},
    leaf_d1: Regs = .{},
    leaf14: Regs = .{},
    leaf19: Regs = .{},
    leaf24: Regs = .{},
    ext1: Regs = .{},
    ext8: Regs = .{},
    xcr0: u64 = 0,
};

const Cached = once.Cached(Info, detectUncached);

/// Reads CPUID once and builds the feature set. The first call initializes;
/// later calls return the published value through an acquire load.
pub fn detect() *const Info {
    return Cached.get();
}

pub fn detectUncached() Info {
    @disableIntrinsics();
    if (comptime builtin.cpu.arch != .x86_64) return .empty;
    return decode(readRaw());
}

fn readRaw() Raw {
    @disableIntrinsics();
    const leaf0 = cpuid(0, 0);
    const leaf1 = if (leaf0.eax >= 1) cpuid(1, 0) else Regs{};
    const leaf7 = if (leaf0.eax >= 7) cpuid(7, 0) else Regs{};
    const leaf7_1 = if (leaf0.eax >= 7 and leaf7.eax >= 1) cpuid(7, 1) else Regs{};
    const leaf_d1 = if (leaf0.eax >= 0xD) cpuid(0xD, 1) else Regs{};
    const leaf14 = if (leaf0.eax >= 0x14) cpuid(0x14, 0) else Regs{};
    const leaf19 = if (leaf0.eax >= 0x19) cpuid(0x19, 0) else Regs{};
    const leaf24 = if (leaf0.eax >= 0x24) cpuid(0x24, 0) else Regs{};
    const ext0 = cpuid(0x8000_0000, 0);
    const ext1 = if (ext0.eax >= 0x8000_0001) cpuid(0x8000_0001, 0) else Regs{};
    const ext8 = if (ext0.eax >= 0x8000_0008) cpuid(0x8000_0008, 0) else Regs{};
    const osxsave = leaf1.ecx & (1 << 27) != 0;
    const avx = leaf1.ecx & (1 << 28) != 0;
    return .{
        .leaf0 = leaf0,
        .leaf1 = leaf1,
        .leaf7 = leaf7,
        .leaf7_1 = leaf7_1,
        .leaf_d1 = leaf_d1,
        .leaf14 = leaf14,
        .leaf19 = leaf19,
        .leaf24 = leaf24,
        .ext1 = ext1,
        .ext8 = ext8,
        .xcr0 = if (osxsave and avx) xgetbv0() else 0,
    };
}

fn decode(raw: Raw) Info {
    @disableIntrinsics();
    const vendor = vendorOf(raw.leaf0);
    const family = (raw.leaf1.eax >> 8) & 0xf;
    const model = (raw.leaf1.eax >> 4) & 0xf;

    var info: Info = .{
        .features = .empty,
        .vendor = vendor,
        .family = if (family == 0xf) family + ((raw.leaf1.eax >> 20) & 0xff) else family,
        .model = if (family == 0x6 or family == 0xf)
            model + (((raw.leaf1.eax >> 16) & 0xf) << 4)
        else
            model,
    };

    const avx_save = (raw.xcr0 & 0x6) == 0x6;
    const avx512_save = (raw.xcr0 & 0xE6) == 0xE6;
    const amx_save = (raw.xcr0 & ((1 << 17) | (1 << 18))) == ((1 << 17) | (1 << 18));
    const apx_save = (raw.xcr0 & (1 << 19)) == (1 << 19);

    set(&info.features, .x87, bit(raw.leaf1.edx, 0));
    set(&info.features, .cx8, bit(raw.leaf1.edx, 8));
    set(&info.features, .cmov, bit(raw.leaf1.edx, 15));
    set(&info.features, .mmx, bit(raw.leaf1.edx, 23));
    set(&info.features, .fxsr, bit(raw.leaf1.edx, 24));
    set(&info.features, .sse, bit(raw.leaf1.edx, 25));
    set(&info.features, .sse2, bit(raw.leaf1.edx, 26));

    set(&info.features, .sse3, bit(raw.leaf1.ecx, 0));
    set(&info.features, .pclmul, bit(raw.leaf1.ecx, 1));
    set(&info.features, .ssse3, bit(raw.leaf1.ecx, 9));
    set(&info.features, .fma, bit(raw.leaf1.ecx, 12) and avx_save);
    set(&info.features, .cx16, bit(raw.leaf1.ecx, 13));
    set(&info.features, .sse4_1, bit(raw.leaf1.ecx, 19));
    set(&info.features, .sse4_2, bit(raw.leaf1.ecx, 20));
    set(&info.features, .movbe, bit(raw.leaf1.ecx, 22));
    set(&info.features, .popcnt, bit(raw.leaf1.ecx, 23));
    set(&info.features, .aes, bit(raw.leaf1.ecx, 25));
    set(&info.features, .xsave, bit(raw.leaf1.ecx, 26) and avx_save);
    set(&info.features, .avx, bit(raw.leaf1.ecx, 28) and avx_save);
    set(&info.features, .f16c, bit(raw.leaf1.ecx, 29) and avx_save);
    set(&info.features, .rdrnd, bit(raw.leaf1.ecx, 30));

    set(&info.features, .sahf, bit(raw.ext1.ecx, 0));
    set(&info.features, .lzcnt, bit(raw.ext1.ecx, 5));
    set(&info.features, .sse4a, bit(raw.ext1.ecx, 6));
    set(&info.features, .prfchw, bit(raw.ext1.ecx, 8));
    set(&info.features, .xop, bit(raw.ext1.ecx, 11) and avx_save);
    set(&info.features, .lwp, bit(raw.ext1.ecx, 15));
    set(&info.features, .fma4, bit(raw.ext1.ecx, 16) and avx_save);
    set(&info.features, .tbm, bit(raw.ext1.ecx, 21));
    set(&info.features, .mwaitx, bit(raw.ext1.ecx, 29));
    set(&info.features, .@"64bit", bit(raw.ext1.edx, 29));
    set(&info.features, .clzero, bit(raw.ext8.ebx, 0));
    set(&info.features, .rdpru, bit(raw.ext8.ebx, 4));
    set(&info.features, .wbnoinvd, bit(raw.ext8.ebx, 9));

    // Leaf 7, subleaf 0.
    set(&info.features, .fsgsbase, bit(raw.leaf7.ebx, 0));
    set(&info.features, .sgx, bit(raw.leaf7.ebx, 2));
    set(&info.features, .bmi, bit(raw.leaf7.ebx, 3));
    set(&info.features, .avx2, bit(raw.leaf7.ebx, 5) and avx_save);
    set(&info.features, .smep, bit(raw.leaf7.ebx, 7));
    set(&info.features, .bmi2, bit(raw.leaf7.ebx, 8));
    set(&info.features, .invpcid, bit(raw.leaf7.ebx, 10));
    set(&info.features, .rtm, bit(raw.leaf7.ebx, 11));
    set(&info.features, .avx512f, bit(raw.leaf7.ebx, 16) and avx512_save);
    set(&info.features, .avx512dq, bit(raw.leaf7.ebx, 17) and avx512_save);
    set(&info.features, .rdseed, bit(raw.leaf7.ebx, 18));
    set(&info.features, .adx, bit(raw.leaf7.ebx, 19));
    set(&info.features, .smap, bit(raw.leaf7.ebx, 20));
    set(&info.features, .avx512ifma, bit(raw.leaf7.ebx, 21) and avx512_save);
    set(&info.features, .clflushopt, bit(raw.leaf7.ebx, 23));
    set(&info.features, .clwb, bit(raw.leaf7.ebx, 24));
    set(&info.features, .avx512pf, bit(raw.leaf7.ebx, 26) and avx512_save);
    set(&info.features, .avx512er, bit(raw.leaf7.ebx, 27) and avx512_save);
    set(&info.features, .avx512cd, bit(raw.leaf7.ebx, 28) and avx512_save);
    set(&info.features, .sha, bit(raw.leaf7.ebx, 29));
    set(&info.features, .avx512bw, bit(raw.leaf7.ebx, 30) and avx512_save);
    set(&info.features, .avx512vl, bit(raw.leaf7.ebx, 31) and avx512_save);

    set(&info.features, .prefetchwt1, bit(raw.leaf7.ecx, 0));
    set(&info.features, .avx512vbmi, bit(raw.leaf7.ecx, 1) and avx512_save);
    set(&info.features, .pku, bit(raw.leaf7.ecx, 4));
    set(&info.features, .waitpkg, bit(raw.leaf7.ecx, 5));
    set(&info.features, .avx512vbmi2, bit(raw.leaf7.ecx, 6) and avx512_save);
    set(&info.features, .shstk, bit(raw.leaf7.ecx, 7));
    set(&info.features, .gfni, bit(raw.leaf7.ecx, 8));
    set(&info.features, .vaes, bit(raw.leaf7.ecx, 9) and avx_save);
    set(&info.features, .vpclmulqdq, bit(raw.leaf7.ecx, 10) and avx_save);
    set(&info.features, .avx512vnni, bit(raw.leaf7.ecx, 11) and avx512_save);
    set(&info.features, .avx512bitalg, bit(raw.leaf7.ecx, 12) and avx512_save);
    set(&info.features, .avx512vpopcntdq, bit(raw.leaf7.ecx, 14) and avx512_save);
    set(&info.features, .rdpid, bit(raw.leaf7.ecx, 22));
    set(&info.features, .kl, bit(raw.leaf7.ecx, 23));
    set(&info.features, .cldemote, bit(raw.leaf7.ecx, 25));
    set(&info.features, .movdiri, bit(raw.leaf7.ecx, 27));
    set(&info.features, .movdir64b, bit(raw.leaf7.ecx, 28));
    set(&info.features, .enqcmd, bit(raw.leaf7.ecx, 29));

    set(&info.features, .uintr, bit(raw.leaf7.edx, 5));
    set(&info.features, .avx512vp2intersect, bit(raw.leaf7.edx, 8) and avx512_save);
    set(&info.features, .serialize, bit(raw.leaf7.edx, 14));
    set(&info.features, .tsxldtrk, bit(raw.leaf7.edx, 16));
    set(&info.features, .pconfig, bit(raw.leaf7.edx, 18));
    set(&info.features, .amx_bf16, bit(raw.leaf7.edx, 22) and amx_save);
    set(&info.features, .avx512fp16, bit(raw.leaf7.edx, 23) and avx512_save);
    set(&info.features, .amx_tile, bit(raw.leaf7.edx, 24) and amx_save);
    set(&info.features, .amx_int8, bit(raw.leaf7.edx, 25) and amx_save);

    // Leaf 7, subleaf 1.
    if (raw.leaf7.eax >= 1) {
        set(&info.features, .sha512, bit(raw.leaf7_1.eax, 0) and avx_save);
        set(&info.features, .sm3, bit(raw.leaf7_1.eax, 1) and avx_save);
        set(&info.features, .sm4, bit(raw.leaf7_1.eax, 2) and avx_save);
        set(&info.features, .raoint, bit(raw.leaf7_1.eax, 3));
        set(&info.features, .avxvnni, bit(raw.leaf7_1.eax, 4) and avx_save);
        set(&info.features, .avx512bf16, bit(raw.leaf7_1.eax, 5) and avx512_save);
        set(&info.features, .cmpccxadd, bit(raw.leaf7_1.eax, 7));
        set(&info.features, .amx_fp16, bit(raw.leaf7_1.eax, 21) and amx_save);
        set(&info.features, .hreset, bit(raw.leaf7_1.eax, 22));
        set(&info.features, .avxifma, bit(raw.leaf7_1.eax, 23) and avx_save);
        set(&info.features, .avxvnniint8, bit(raw.leaf7_1.edx, 4) and avx_save);
        set(&info.features, .avxneconvert, bit(raw.leaf7_1.edx, 5) and avx_save);
        set(&info.features, .amx_complex, bit(raw.leaf7_1.edx, 8) and amx_save);
        set(&info.features, .avxvnniint16, bit(raw.leaf7_1.edx, 10) and avx_save);
        set(&info.features, .prefetchi, bit(raw.leaf7_1.edx, 14));
        set(&info.features, .usermsr, bit(raw.leaf7_1.edx, 15));
        set(&info.features, .egpr, bit(raw.leaf7_1.edx, 21) and apx_save);
        set(&info.features, .push2pop2, bit(raw.leaf7_1.edx, 21) and apx_save);
        set(&info.features, .ppx, bit(raw.leaf7_1.edx, 21) and apx_save);
        set(&info.features, .ndd, bit(raw.leaf7_1.edx, 21) and apx_save);
        set(&info.features, .ccmp, bit(raw.leaf7_1.edx, 21) and apx_save);
        set(&info.features, .nf, bit(raw.leaf7_1.edx, 21) and apx_save);
        set(&info.features, .cf, bit(raw.leaf7_1.edx, 21) and apx_save);
        set(&info.features, .zu, bit(raw.leaf7_1.edx, 21) and apx_save);
    }

    set(&info.features, .xsaveopt, bit(raw.leaf_d1.eax, 0) and avx_save);
    set(&info.features, .xsavec, bit(raw.leaf_d1.eax, 1) and avx_save);
    set(&info.features, .xsaves, bit(raw.leaf_d1.eax, 3) and avx_save);
    set(&info.features, .ptwrite, bit(raw.leaf14.ebx, 4));
    set(&info.features, .widekl, bit(raw.leaf19.ebx, 2));
    const avx10_ver = raw.leaf24.ebx & 0xff;
    const has_avx10 = bit(raw.leaf7_1.edx, 19);
    set(&info.features, .avx10_1, has_avx10 and avx10_ver >= 1 and avx512_save);
    set(&info.features, .avx10_2, has_avx10 and avx10_ver >= 2 and avx512_save);
    populateDependencies(&info.features);
    return info;
}

/// Close `set` under feature dependencies without an array copy. The std
/// helper copies the eight-word set by value; in a Debug build that copy is
/// a `memcpy` call, and detection must run inside a caller's own memcpy.
fn populateDependencies(features: *Set) void {
    @setEvalBranchQuota(1_000_000);
    const all = std.Target.Cpu.Arch.x86_64.allFeaturesList();
    var old: [Set.usize_count]usize = undefined;
    for (0..Set.usize_count) |i| old[i] = features.ints[i];
    while (true) {
        for (all, 0..) |*feature, index_usize| {
            const word = index_usize / @bitSizeOf(usize);
            const bit_index: std.math.Log2Int(usize) = @intCast(index_usize % @bitSizeOf(usize));
            if (features.ints[word] & (@as(usize, 1) << bit_index) != 0) {
                for (0..Set.usize_count) |i| features.ints[i] |= feature.dependencies.ints[i];
            }
        }
        var changed = false;
        for (0..Set.usize_count) |i| {
            if (old[i] != features.ints[i]) {
                old[i] = features.ints[i];
                changed = true;
            }
        }
        if (!changed) return;
    }
}

fn vendorOf(leaf0: Regs) Vendor {
    // The three words spell the vendor in the order EBX, EDX, ECX, little
    // endian inside each word.
    if (leaf0.ebx == 0x756e6547 and leaf0.edx == 0x49656e69 and leaf0.ecx == 0x6c65746e)
        return .intel;
    if (leaf0.ebx == 0x68747541 and leaf0.edx == 0x69746e65 and leaf0.ecx == 0x444d4163)
        return .amd;
    return .other;
}

fn set(features: *Set, feature: x86.Feature, on: bool) void {
    if (on) features.addFeature(@intCast(@backingInt(feature)));
}

inline fn bit(input: u32, offset: u5) bool {
    return (input >> offset) & 1 != 0;
}

fn cpuid(leaf: u32, subleaf: u32) Regs {
    @disableIntrinsics();
    var eax: u32 = undefined;
    var ebx: u32 = undefined;
    var ecx: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("cpuid"
        : [eax] "={eax}" (eax),
          [ebx] "={ebx}" (ebx),
          [ecx] "={ecx}" (ecx),
          [edx] "={edx}" (edx),
        : [leaf] "{eax}" (leaf),
          [subleaf] "{ecx}" (subleaf),
    );
    return .{ .eax = eax, .ebx = ebx, .ecx = ecx, .edx = edx };
}

fn xgetbv0() u64 {
    @disableIntrinsics();
    var eax: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("xgetbv"
        : [eax] "={eax}" (eax),
          [edx] "={edx}" (edx),
        : [index] "{ecx}" (@as(u32, 0)),
    );
    return @as(u64, edx) << 32 | eax;
}

/// A synthetic Haswell-like host: AVX2 with OS support for YMM state.
fn haswell() Raw {
    return .{
        .leaf0 = .{ .eax = 0xd, .ebx = 0x756e6547, .edx = 0x49656e69, .ecx = 0x6c65746e },
        .leaf1 = .{
            .eax = 0x000306c3,
            .ecx = (1 << 0) | (1 << 9) | (1 << 12) | (1 << 13) | (1 << 19) | (1 << 20) |
                (1 << 22) | (1 << 23) | (1 << 25) | (1 << 26) | (1 << 27) | (1 << 28) | (1 << 29),
            .edx = (1 << 15) | (1 << 23) | (1 << 24) | (1 << 25) | (1 << 26),
        },
        .leaf7 = .{
            .eax = 0,
            .ebx = (1 << 3) | (1 << 5) | (1 << 8),
        },
        .ext1 = .{
            .ecx = (1 << 0) | (1 << 5),
            .edx = 1 << 29,
        },
        .xcr0 = 0x7,
    };
}

test "decode selects v3 on a Haswell-like host" {
    const info = decode(haswell());
    try testing.expectEqual(Vendor.intel, info.vendor);
    try testing.expect(info.has(.avx2));
    try testing.expect(info.has(.bmi2));
    try testing.expect(!info.has(.avx512f));
    const chosen = info.select(&x86_64_levels).?;
    try testing.expectEqualStrings("v3", chosen.id);
}

test "XCR0 without YMM state removes AVX features" {
    var raw = haswell();
    raw.xcr0 = 0;
    const info = decode(raw);
    try testing.expect(!info.has(.avx));
    try testing.expect(!info.has(.avx2));
    try testing.expect(!info.has(.fma));
    const chosen = info.select(&x86_64_levels).?;
    try testing.expectEqualStrings("v2", chosen.id);
}

test "AVX-512 requires XCR0 ZMM state" {
    var raw = haswell();
    raw.leaf7.ebx |= (1 << 16) | (1 << 17) | (1 << 28) | (1 << 30) | (1 << 31);
    raw.leaf7.ecx = (1 << 1) | (1 << 6) | (1 << 8) | (1 << 12) | (1 << 14);
    raw.xcr0 = 0xE7;
    const full = decode(raw);
    try testing.expect(full.has(.avx512f));
    try testing.expect(full.has(.avx512vbmi));
    try testing.expectEqualStrings("v4", full.select(&x86_64_levels).?.id);

    raw.xcr0 = 0x7;
    const masked = decode(raw);
    try testing.expect(!masked.has(.avx512f));
    try testing.expect(!masked.has(.avx512vbmi));
    try testing.expectEqualStrings("v3", masked.select(&x86_64_levels).?.id);
}

test "a custom level selects on its own features" {
    const ext = [_]x86.Feature{.avx512vbmi};
    var raw = haswell();
    raw.leaf7.ebx |= (1 << 16) | (1 << 17) | (1 << 28) | (1 << 30) | (1 << 31);
    raw.leaf7.ecx = 1 << 1;
    raw.xcr0 = 0xE7;
    const custom = [_]Level{.{
        .id = "v4-ext",
        .model = &x86.cpu.x86_64_v4,
        .add = &ext,
        .need = &[_]x86.Feature{ .avx512f, .avx512vbmi },
    }};
    const info = decode(raw);
    try testing.expectEqualStrings("v4-ext", info.select(&custom).?.id);
    raw.leaf7.ecx = 0;
    const after = decode(raw);
    try testing.expect(!after.has(.avx512vbmi));
    try testing.expect(after.select(&custom) == null);
}

test "decode covers xsave subleaves, ptwrite, widekl, and AVX10" {
    var raw = haswell();
    raw.leaf7.eax = 1;
    raw.leaf7_1.edx = 1 << 19;
    raw.leaf_d1.eax = (1 << 0) | (1 << 1) | (1 << 3);
    raw.leaf14.ebx = 1 << 4;
    raw.leaf19.ebx = 1 << 2;
    raw.leaf24.ebx = 2;
    raw.xcr0 = 0xE7;
    const info = decode(raw);
    try testing.expect(info.has(.xsaveopt));
    try testing.expect(info.has(.xsavec));
    try testing.expect(info.has(.xsaves));
    try testing.expect(info.has(.ptwrite));
    try testing.expect(info.has(.widekl));
    try testing.expect(info.has(.avx10_1));
    try testing.expect(info.has(.avx10_2));
}

test "derived features follow their dependencies" {
    const info = decode(haswell());
    try testing.expect(info.has(.sse4_2));
    try testing.expect(info.has(.crc32));
    try testing.expect(info.has(.avx2));
}

test "AVX10 and SHA512 do not restore features the OS state removed" {
    var raw = haswell();
    raw.leaf7.eax = 1;
    raw.leaf7_1.edx = 1 << 19;
    raw.leaf24.ebx = 2;
    raw.xcr0 = 0x7;
    const avx10 = decode(raw);
    try testing.expect(!avx10.has(.avx512f));
    try testing.expect(!avx10.has(.avx10_1));
    try testing.expect(!avx10.has(.avx10_2));
    try testing.expect(avx10.has(.avx2));

    var sha = haswell();
    sha.leaf7.eax = 1;
    sha.leaf7_1.eax = 1;
    sha.xcr0 = 0;
    const no_avx = decode(sha);
    try testing.expect(!no_avx.has(.avx));
    try testing.expect(!no_avx.has(.avx2));
    try testing.expect(!no_avx.has(.sha512));
}

test "AMD vendor and family/model decoding" {
    var raw = haswell();
    raw.leaf0 = .{ .eax = 0xd, .ebx = 0x68747541, .edx = 0x69746e65, .ecx = 0x444d4163 };
    raw.leaf1.eax = 0x00a20f10;
    const info = decode(raw);
    try testing.expectEqual(Vendor.amd, info.vendor);
    try testing.expectEqual(@as(u32, 0x19), info.family);
}

test "detect is safe to call from many threads" {
    const Worker = struct {
        fn run(results: **const Info) void {
            results.* = detect();
        }
    };
    var results: [4]*const Info = undefined;
    var threads: [4]std.Thread = undefined;
    for (&threads, 0..) |*thread, i| {
        thread.* = try std.Thread.spawn(.{}, Worker.run, .{&results[i]});
    }
    for (threads) |thread| thread.join();
    for (results) |r| {
        try testing.expectEqual(detect().vendor, r.vendor);
        try testing.expect(detect().features.eql(r.features));
        try testing.expectEqual(r, detect());
    }
}
