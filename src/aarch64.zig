//! Runtime aarch64 feature detection from Linux HWCAP/HWCAP2 or macOS
//! sysctls, plus the MIDR implementer and part when Linux exposes it.

const std = @import("std");
const testing = std.testing;
const builtin = @import("builtin");

const once = @import("once.zig");

pub const Feature = enum {
    neon,
    aes,
    pmull,
    sha1,
    sha2,
    crc32,
    atomics,
    fphp,
    asimdhp,
    asimdrdm,
    jscvt,
    fcma,
    lrcpc,
    sha3,
    sm3,
    sm4,
    asimddp,
    sha512,
    sve,
    asimdfhm,
    dit,
    flagm,
    ssbs,
    sve2,
};

pub const Info = struct {
    features: std.EnumSet(Feature),
    /// MIDR_EL1 implementer and part on Linux, when CPUID is exposed.
    implementer: ?u8,
    part: ?u12,

    /// Whether `feature` is present.
    pub fn has(self: *const Info, feature: Feature) bool {
        return self.features.contains(feature);
    }

    /// Whether every feature in `features` is present.
    pub fn hasAll(self: *const Info, features: []const Feature) bool {
        for (features) |feature| {
            if (!self.has(feature)) return false;
        }
        return true;
    }
};

const empty_info: Info = .{
    .features = .empty,
    .implementer = null,
    .part = null,
};

const Cached = once.Cached(Info, detectUncached);

/// Reads the host's aarch64 feature bits once. Thread safe.
pub fn detect() *const Info {
    return Cached.get();
}

/// Reads the host's aarch64 feature bits without the cache.
pub fn detectUncached() Info {
    @disableIntrinsics();
    if (comptime builtin.cpu.arch != .aarch64) return empty_info;
    if (comptime builtin.os.tag == .linux) {
        const hwcap = armHwcap();
        var info = decodeLinux(hwcap, armHwcap2());
        if (hwcap & hwcap_bits.cpuid != 0) {
            const midr = asm volatile ("mrs %[ret], MIDR_EL1"
                : [ret] "=r" (-> u64),
            );
            info.implementer = @truncate(midr >> 24);
            info.part = @truncate(midr >> 4);
        }
        return info;
    }
    if (comptime builtin.os.tag == .macos) return decodeMacos();
    return empty_info;
}

const hwcap_bits = struct {
    const asimd: usize = 1 << 1;
    const aes: usize = 1 << 3;
    const pmull: usize = 1 << 4;
    const sha1: usize = 1 << 5;
    const sha2: usize = 1 << 6;
    const crc32: usize = 1 << 7;
    const atomics: usize = 1 << 8;
    const fphp: usize = 1 << 9;
    const asimdhp: usize = 1 << 10;
    const cpuid: usize = 1 << 11;
    const asimdrdm: usize = 1 << 12;
    const jscvt: usize = 1 << 13;
    const fcma: usize = 1 << 14;
    const lrcpc: usize = 1 << 15;
    const sha3: usize = 1 << 17;
    const sm3: usize = 1 << 18;
    const sm4: usize = 1 << 19;
    const asimddp: usize = 1 << 20;
    const sha512: usize = 1 << 21;
    const sve: usize = 1 << 22;
    const asimdfhm: usize = 1 << 23;
    const dit: usize = 1 << 24;
    const flagm: usize = 1 << 27;
    const ssbs: usize = 1 << 28;
};

const hwcap2_bits = struct {
    const sve2: usize = 1 << 1;
};

const feature_bits = [_]struct { feature: Feature, bit: usize }{
    .{ .feature = .neon, .bit = hwcap_bits.asimd },
    .{ .feature = .aes, .bit = hwcap_bits.aes },
    .{ .feature = .pmull, .bit = hwcap_bits.pmull },
    .{ .feature = .sha1, .bit = hwcap_bits.sha1 },
    .{ .feature = .sha2, .bit = hwcap_bits.sha2 },
    .{ .feature = .crc32, .bit = hwcap_bits.crc32 },
    .{ .feature = .atomics, .bit = hwcap_bits.atomics },
    .{ .feature = .fphp, .bit = hwcap_bits.fphp },
    .{ .feature = .asimdhp, .bit = hwcap_bits.asimdhp },
    .{ .feature = .asimdrdm, .bit = hwcap_bits.asimdrdm },
    .{ .feature = .jscvt, .bit = hwcap_bits.jscvt },
    .{ .feature = .fcma, .bit = hwcap_bits.fcma },
    .{ .feature = .lrcpc, .bit = hwcap_bits.lrcpc },
    .{ .feature = .sha3, .bit = hwcap_bits.sha3 },
    .{ .feature = .sm3, .bit = hwcap_bits.sm3 },
    .{ .feature = .sm4, .bit = hwcap_bits.sm4 },
    .{ .feature = .asimddp, .bit = hwcap_bits.asimddp },
    .{ .feature = .sha512, .bit = hwcap_bits.sha512 },
    .{ .feature = .sve, .bit = hwcap_bits.sve },
    .{ .feature = .asimdfhm, .bit = hwcap_bits.asimdfhm },
    .{ .feature = .dit, .bit = hwcap_bits.dit },
    .{ .feature = .flagm, .bit = hwcap_bits.flagm },
    .{ .feature = .ssbs, .bit = hwcap_bits.ssbs },
    .{ .feature = .sve2, .bit = hwcap2_bits.sve2 },
};

fn decodeLinux(hwcap: usize, hwcap2: usize) Info {
    var features: std.EnumSet(Feature) = .empty;
    for (feature_bits) |entry| {
        const bits = if (entry.feature == .sve2) hwcap2 else hwcap;
        if (bits & entry.bit != 0) features.insert(entry.feature);
    }
    return .{ .features = features, .implementer = null, .part = null };
}

fn armHwcap() usize {
    if (comptime builtin.os.tag != .linux) return 0;
    if (builtin.link_libc) return std.c.getauxval(std.elf.AT.HWCAP);
    const auxv = std.os.linux.elf_aux_maybe orelse return 0;
    var i: usize = 0;
    while (auxv[i].a_type != std.elf.AT.NULL) : (i += 1) {
        if (auxv[i].a_type == std.elf.AT.HWCAP) return auxv[i].a_un.a_val;
    }
    return 0;
}

fn armHwcap2() usize {
    if (comptime builtin.os.tag != .linux) return 0;
    if (builtin.link_libc) return std.c.getauxval(std.elf.AT.HWCAP2);
    const auxv = std.os.linux.elf_aux_maybe orelse return 0;
    var i: usize = 0;
    while (auxv[i].a_type != std.elf.AT.NULL) : (i += 1) {
        if (auxv[i].a_type == std.elf.AT.HWCAP2) return auxv[i].a_un.a_val;
    }
    return 0;
}

fn darwinSysctlBool(name: [*:0]const u8) bool {
    if (comptime builtin.os.tag != .macos) return false;
    var value: c_int = 0;
    var len: usize = @sizeOf(c_int);
    return std.c.sysctlbyname(name, &value, &len, null, 0) == 0 and value != 0;
}

fn decodeMacos() Info {
    var features: std.EnumSet(Feature) = .empty;
    features.insert(.neon);
    if (darwinSysctlBool("hw.optional.arm.FEAT_AES")) features.insert(.aes);
    if (darwinSysctlBool("hw.optional.arm.FEAT_PMULL")) features.insert(.pmull);
    if (darwinSysctlBool("hw.optional.arm.FEAT_SHA3") or
        darwinSysctlBool("hw.optional.armv8_2_sha3")) features.insert(.sha3);
    if (darwinSysctlBool("hw.optional.arm.FEAT_SHA512") or
        darwinSysctlBool("hw.optional.armv8_2_sha512")) features.insert(.sha512);
    return .{ .features = features, .implementer = null, .part = null };
}

test "decodeLinux maps HWCAP and HWCAP2 bits" {
    const info = decodeLinux(
        hwcap_bits.asimd | hwcap_bits.aes | hwcap_bits.pmull | hwcap_bits.sha3,
        hwcap2_bits.sve2,
    );
    try testing.expect(info.has(.neon));
    try testing.expect(info.has(.aes));
    try testing.expect(info.has(.pmull));
    try testing.expect(info.has(.sha3));
    try testing.expect(info.has(.sve2));
    try testing.expect(!info.has(.sha512));
    try testing.expect(!info.has(.sve));
}

test "detect returns the same cached value" {
    try testing.expectEqual(detect(), detect());
}
