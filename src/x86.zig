//! Runtime x86-64 CPU facts. CPUID and XCR0 once, then a feature set in the
//! compiler's own representation so `std.Target.x86.featureSetHas` reads it.

const std = @import("std");
const Set = std.Target.Cpu.Feature.Set;
const x86 = std.Target.x86;
const testing = std.testing;
const builtin = @import("builtin");

const level = @import("level.zig");
const Level = level.Level;

pub const Info = struct {
    features: Set,
    vendor: Vendor,
    family: u32,
    model: u32,

    pub fn has(self: Info, comptime feature: x86.Feature) bool {
        return x86.featureSetHas(self.features, feature);
    }

    pub fn hasAll(self: Info, features: []const x86.Feature) bool {
        for (features) |feature| {
            if (!self.features.isEnabled(@intCast(@backingInt(feature)))) return false;
        }
        return true;
    }

    /// The best level in `levels` the host can run, or null when it can run none.
    pub fn select(self: Info, levels: []const Level) ?Level {
        for (levels) |level_| {
            if (self.hasAll(level_.need())) return level_;
        }
        return null;
    }
};

pub const Vendor = enum { intel, amd, other };

const Regs = struct {
    eax: u32 = 0,
    ebx: u32 = 0,
    ecx: u32 = 0,
    edx: u32 = 0,
};

/// Reads CPUID once and builds the feature set. Safe to call from any
/// thread; two calls store the same values, so the cache race is benign.
pub fn detect() Info {
    @disableIntrinsics();
    if (cached) |info| return info;
    const info = detectUncached();
    cached = info;
    return info;
}

var cached: ?Info = null;

pub fn detectUncached() Info {
    @disableIntrinsics();
    if (comptime builtin.cpu.arch != .x86_64) return empty();

    const leaf0 = cpuid(0, 0);
    const leaf1 = if (leaf0.eax >= 1) cpuid(1, 0) else Regs{};
    const leaf7 = if (leaf0.eax >= 7) cpuid(7, 0) else Regs{};
    const ext_max = cpuid(0x8000_0000, 0).eax;
    const ext1 = if (ext_max >= 0x8000_0001) cpuid(0x8000_0001, 0) else Regs{};

    var info: Info = .{
        .features = .empty,
        .vendor = vendor(leaf0),
        .family = 0,
        .model = 0,
    };

    const family = (leaf1.eax >> 8) & 0xf;
    const model = (leaf1.eax >> 4) & 0xf;
    info.family = if (family == 0xf) family + ((leaf1.eax >> 20) & 0xff) else family;
    info.model = if (family == 0x6 or family == 0xf)
        model + (((leaf1.eax >> 16) & 0xf) << 4)
    else
        model;

    add(&info.features, .sse2, leaf1.edx & (1 << 26) != 0);
    add(&info.features, .sse3, leaf1.ecx & (1 << 0) != 0);
    add(&info.features, .ssse3, leaf1.ecx & (1 << 9) != 0);
    add(&info.features, .fma, leaf1.ecx & (1 << 12) != 0);
    add(&info.features, .cx16, leaf1.ecx & (1 << 13) != 0);
    add(&info.features, .sse4_1, leaf1.ecx & (1 << 19) != 0);
    add(&info.features, .sse4_2, leaf1.ecx & (1 << 20) != 0);
    add(&info.features, .movbe, leaf1.ecx & (1 << 22) != 0);
    add(&info.features, .popcnt, leaf1.ecx & (1 << 23) != 0);
    add(&info.features, .xsave, leaf1.ecx & (1 << 26) != 0);
    add(&info.features, .avx, leaf1.ecx & (1 << 28) != 0);
    add(&info.features, .f16c, leaf1.ecx & (1 << 29) != 0);

    add(&info.features, .bmi, leaf7.ebx & (1 << 3) != 0);
    add(&info.features, .avx2, leaf7.ebx & (1 << 5) != 0);
    add(&info.features, .bmi2, leaf7.ebx & (1 << 8) != 0);
    add(&info.features, .avx512f, leaf7.ebx & (1 << 16) != 0);
    add(&info.features, .avx512dq, leaf7.ebx & (1 << 17) != 0);
    add(&info.features, .avx512cd, leaf7.ebx & (1 << 28) != 0);
    add(&info.features, .avx512bw, leaf7.ebx & (1 << 30) != 0);
    add(&info.features, .avx512vl, leaf7.ebx & (1 << 31) != 0);

    add(&info.features, .sahf, ext1.ecx & (1 << 0) != 0);
    add(&info.features, .lzcnt, ext1.ecx & (1 << 5) != 0);

    // AVX and AVX-512 are only usable when the OS saves their state. A
    // hypervisor can expose the CPUID bit and mask XCR0.
    const osxsave = leaf1.ecx & (1 << 27) != 0;
    const xcr0 = if (osxsave) xgetbv0() else 0;
    if (xcr0 & 0b110 != 0b110) {
        for ([_]x86.Feature{ .avx, .avx2, .f16c, .fma }) |f| remove(&info.features, f);
    }
    if (xcr0 & 0b1110_0000 != 0b1110_0000) {
        for ([_]x86.Feature{
            .avx512f, .avx512bw, .avx512cd, .avx512dq, .avx512vl,
        }) |f| remove(&info.features, f);
    }
    return info;
}

fn empty() Info {
    return .{ .features = .empty, .vendor = .other, .family = 0, .model = 0 };
}

fn vendor(leaf0: Regs) Vendor {
    // The three words spell the vendor in the order EBX, EDX, ECX, little
    // endian inside each word.
    if (leaf0.ebx == 0x756e6547 and leaf0.edx == 0x49656e69 and leaf0.ecx == 0x6c65746e)
        return .intel;
    if (leaf0.ebx == 0x68747541 and leaf0.edx == 0x69746e65 and leaf0.ecx == 0x444d4163)
        return .amd;
    return .other;
}

fn add(set: *Set, comptime feature: x86.Feature, on: bool) void {
    if (on) set.addFeature(@intCast(@backingInt(feature)));
}

fn remove(set: *Set, feature: x86.Feature) void {
    set.removeFeature(@intCast(@backingInt(feature)));
}

fn cpuid(leaf: u32, subleaf: u32) Regs {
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
    var eax: u32 = undefined;
    var edx: u32 = undefined;
    asm volatile ("xgetbv"
        : [eax] "={eax}" (eax),
          [edx] "={edx}" (edx),
        : [index] "{ecx}" (@as(u32, 0)),
    );
    return @as(u64, edx) << 32 | eax;
}

test "vendor decode" {
    try testing.expectEqual(
        Vendor.intel,
        vendor(.{ .ebx = 0x756e6547, .edx = 0x49656e69, .ecx = 0x6c65746e }),
    );
}
