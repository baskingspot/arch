//! Runtime aarch64 feature detection from Linux HWCAP/HWCAP2/HWCAP3 or
//! macOS sysctls, with the SVE vector length and the MIDR implementer and part
//! when Linux exposes them.

const std = @import("std");
const testing = std.testing;
const builtin = @import("builtin");

const once = @import("once.zig");

pub const Feature = enum {
    fp,
    neon,
    evtstrm,
    aes,
    pmull,
    sha1,
    sha2,
    crc32,
    atomics,
    fphp,
    asimdhp,
    cpuid,
    asimdrdm,
    jscvt,
    fcma,
    lrcpc,
    dcpop,
    sha3,
    sm3,
    sm4,
    asimddp,
    sha512,
    sve,
    asimdfhm,
    dit,
    uscat,
    ilrcpc,
    flagm,
    ssbs,
    sb,
    paca,
    pacg,
    gcs,
    cmpbr,
    fprcvt,
    f8mm8,
    f8mm4,
    sve_f16mm,
    sve_eltperm,
    sve_aes2,
    sve_bfscale,
    sve2p2,
    sme2p2,
    sme_sbitperm,
    sme_aes,
    sme_sfexpa,
    sme_stmop,
    sme_smop4,
    dcpodp,
    sve2,
    sveaes,
    svepmull,
    svebitperm,
    svesha3,
    svesm4,
    flagm2,
    frint,
    svei8mm,
    svef32mm,
    svef64mm,
    svebf16,
    i8mm,
    bf16,
    dgh,
    rng,
    bti,
    mte,
    ecv,
    afp,
    rpres,
    mte3,
    sme,
    sme_i16i64,
    sme_f64f64,
    sme_i8i32,
    sme_f16f32,
    sme_b16f32,
    sme_f32f32,
    sme_fa64,
    wfxt,
    ebf16,
    sve_ebf16,
    cssc,
    rprfm,
    sve2p1,
    sme2,
    sme2p1,
    sme_i16i32,
    sme_bi32i32,
    sme_b16b16,
    sme_f16f16,
    mops,
    hbc,
    sve_b16b16,
    lrcpc3,
    lse128,
    fpmr,
    lut,
    faminmax,
    f8cvt,
    f8fma,
    f8dp4,
    f8dp2,
    f8e4m3,
    f8e5m2,
    sme_lutv2,
    sme_f8f16,
    sme_f8f32,
    sme_sf8fma,
    sme_sf8dp4,
    sme_sf8dp2,
    poe,
    mte_far,
    mte_store_only,
    lsfe,
    ls64,
    sve_b16mm,
    sve2p3,
    sme_lut6,
    sme2p3,
    f16mm,
    f16f32dot,
    f16f32mm,
    sve_lut6,
};

/// An aarch64 level adds the SVE vector length requirement that x86 levels
/// do not have.
pub const Level = struct {
    id: []const u8,
    model: *const std.Target.Cpu.Model,
    add: []const Feature,
    need: []const Feature,
    /// Minimum SVE vector length in bytes required, or 0 when no vector
    /// length requirement applies.
    min_sve_bytes: u16,

    pub fn eql(self: Level, other: Level) bool {
        return std.mem.eql(u8, self.id, other.id);
    }
};

pub const Info = struct {
    features: std.EnumSet(Feature),
    /// MIDR_EL1 implementer and part on Linux, when CPUID is exposed.
    implementer: ?u8,
    part: ?u12,
    /// SVE vector length in bytes when SVE is usable, otherwise null.
    sve_bytes: ?u16,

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

    /// The best level in `levels` the host can run, or null when it can run none.
    pub fn select(self: *const Info, list: []const Level) ?Level {
        for (list) |level_| {
            if (!self.hasAll(level_.need)) continue;
            if (level_.min_sve_bytes != 0) {
                const bytes = self.sve_bytes orelse continue;
                if (bytes < level_.min_sve_bytes) continue;
            }
            return level_;
        }
        return null;
    }
};

const empty_info: Info = .{
    .features = .empty,
    .implementer = null,
    .part = null,
    .sve_bytes = null,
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
        const sve_bytes = if (hwcap & hwcap_bits.sve != 0) readSveBytes() else null;
        var info = decodeLinux(hwcap, armHwcap2(), armHwcap3(), sve_bytes);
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
    const fp: usize = 1 << 0;
    const asimd: usize = 1 << 1;
    const evtstrm: usize = 1 << 2;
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
    const dcpop: usize = 1 << 16;
    const sha3: usize = 1 << 17;
    const sm3: usize = 1 << 18;
    const sm4: usize = 1 << 19;
    const asimddp: usize = 1 << 20;
    const sha512: usize = 1 << 21;
    const sve: usize = 1 << 22;
    const asimdfhm: usize = 1 << 23;
    const dit: usize = 1 << 24;
    const uscat: usize = 1 << 25;
    const ilrcpc: usize = 1 << 26;
    const flagm: usize = 1 << 27;
    const ssbs: usize = 1 << 28;
    const sb: usize = 1 << 29;
    const paca: usize = 1 << 30;
    const pacg: usize = 1 << 31;
    const gcs: usize = 1 << 32;
    const cmpbr: usize = 1 << 33;
    const fprcvt: usize = 1 << 34;
    const f8mm8: usize = 1 << 35;
    const f8mm4: usize = 1 << 36;
    const sve_f16mm: usize = 1 << 37;
    const sve_eltperm: usize = 1 << 38;
    const sve_aes2: usize = 1 << 39;
    const sve_bfscale: usize = 1 << 40;
    const sve2p2: usize = 1 << 41;
    const sme2p2: usize = 1 << 42;
    const sme_sbitperm: usize = 1 << 43;
    const sme_aes: usize = 1 << 44;
    const sme_sfexpa: usize = 1 << 45;
    const sme_stmop: usize = 1 << 46;
    const sme_smop4: usize = 1 << 47;
};

const hwcap2_bits = struct {
    const dcpodp: usize = 1 << 0;
    const sve2: usize = 1 << 1;
    const sveaes: usize = 1 << 2;
    const svepmull: usize = 1 << 3;
    const svebitperm: usize = 1 << 4;
    const svesha3: usize = 1 << 5;
    const svesm4: usize = 1 << 6;
    const flagm2: usize = 1 << 7;
    const frint: usize = 1 << 8;
    const svei8mm: usize = 1 << 9;
    const svef32mm: usize = 1 << 10;
    const svef64mm: usize = 1 << 11;
    const svebf16: usize = 1 << 12;
    const i8mm: usize = 1 << 13;
    const bf16: usize = 1 << 14;
    const dgh: usize = 1 << 15;
    const rng: usize = 1 << 16;
    const bti: usize = 1 << 17;
    const mte: usize = 1 << 18;
    const ecv: usize = 1 << 19;
    const afp: usize = 1 << 20;
    const rpres: usize = 1 << 21;
    const mte3: usize = 1 << 22;
    const sme: usize = 1 << 23;
    const sme_i16i64: usize = 1 << 24;
    const sme_f64f64: usize = 1 << 25;
    const sme_i8i32: usize = 1 << 26;
    const sme_f16f32: usize = 1 << 27;
    const sme_b16f32: usize = 1 << 28;
    const sme_f32f32: usize = 1 << 29;
    const sme_fa64: usize = 1 << 30;
    const wfxt: usize = 1 << 31;
    const ebf16: usize = 1 << 32;
    const sve_ebf16: usize = 1 << 33;
    const cssc: usize = 1 << 34;
    const rprfm: usize = 1 << 35;
    const sve2p1: usize = 1 << 36;
    const sme2: usize = 1 << 37;
    const sme2p1: usize = 1 << 38;
    const sme_i16i32: usize = 1 << 39;
    const sme_bi32i32: usize = 1 << 40;
    const sme_b16b16: usize = 1 << 41;
    const sme_f16f16: usize = 1 << 42;
    const mops: usize = 1 << 43;
    const hbc: usize = 1 << 44;
    const sve_b16b16: usize = 1 << 45;
    const lrcpc3: usize = 1 << 46;
    const lse128: usize = 1 << 47;
    const fpmr: usize = 1 << 48;
    const lut: usize = 1 << 49;
    const faminmax: usize = 1 << 50;
    const f8cvt: usize = 1 << 51;
    const f8fma: usize = 1 << 52;
    const f8dp4: usize = 1 << 53;
    const f8dp2: usize = 1 << 54;
    const f8e4m3: usize = 1 << 55;
    const f8e5m2: usize = 1 << 56;
    const sme_lutv2: usize = 1 << 57;
    const sme_f8f16: usize = 1 << 58;
    const sme_f8f32: usize = 1 << 59;
    const sme_sf8fma: usize = 1 << 60;
    const sme_sf8dp4: usize = 1 << 61;
    const sme_sf8dp2: usize = 1 << 62;
    const poe: usize = 1 << 63;
};

const hwcap3_bits = struct {
    const mte_far: usize = 1 << 0;
    const mte_store_only: usize = 1 << 1;
    const lsfe: usize = 1 << 2;
    const ls64: usize = 1 << 3;
    const sve_b16mm: usize = 1 << 4;
    const sve2p3: usize = 1 << 5;
    const sme_lut6: usize = 1 << 6;
    const sme2p3: usize = 1 << 7;
    const f16mm: usize = 1 << 8;
    const f16f32dot: usize = 1 << 9;
    const f16f32mm: usize = 1 << 10;
    const sve_lut6: usize = 1 << 11;
};

const hwcap_features = [_]struct { feature: Feature, bit: usize }{
    .{ .feature = .fp, .bit = hwcap_bits.fp },
    .{ .feature = .neon, .bit = hwcap_bits.asimd },
    .{ .feature = .evtstrm, .bit = hwcap_bits.evtstrm },
    .{ .feature = .aes, .bit = hwcap_bits.aes },
    .{ .feature = .pmull, .bit = hwcap_bits.pmull },
    .{ .feature = .sha1, .bit = hwcap_bits.sha1 },
    .{ .feature = .sha2, .bit = hwcap_bits.sha2 },
    .{ .feature = .crc32, .bit = hwcap_bits.crc32 },
    .{ .feature = .atomics, .bit = hwcap_bits.atomics },
    .{ .feature = .fphp, .bit = hwcap_bits.fphp },
    .{ .feature = .asimdhp, .bit = hwcap_bits.asimdhp },
    .{ .feature = .cpuid, .bit = hwcap_bits.cpuid },
    .{ .feature = .asimdrdm, .bit = hwcap_bits.asimdrdm },
    .{ .feature = .jscvt, .bit = hwcap_bits.jscvt },
    .{ .feature = .fcma, .bit = hwcap_bits.fcma },
    .{ .feature = .lrcpc, .bit = hwcap_bits.lrcpc },
    .{ .feature = .dcpop, .bit = hwcap_bits.dcpop },
    .{ .feature = .sha3, .bit = hwcap_bits.sha3 },
    .{ .feature = .sm3, .bit = hwcap_bits.sm3 },
    .{ .feature = .sm4, .bit = hwcap_bits.sm4 },
    .{ .feature = .asimddp, .bit = hwcap_bits.asimddp },
    .{ .feature = .sha512, .bit = hwcap_bits.sha512 },
    .{ .feature = .sve, .bit = hwcap_bits.sve },
    .{ .feature = .asimdfhm, .bit = hwcap_bits.asimdfhm },
    .{ .feature = .dit, .bit = hwcap_bits.dit },
    .{ .feature = .uscat, .bit = hwcap_bits.uscat },
    .{ .feature = .ilrcpc, .bit = hwcap_bits.ilrcpc },
    .{ .feature = .flagm, .bit = hwcap_bits.flagm },
    .{ .feature = .ssbs, .bit = hwcap_bits.ssbs },
    .{ .feature = .sb, .bit = hwcap_bits.sb },
    .{ .feature = .paca, .bit = hwcap_bits.paca },
    .{ .feature = .pacg, .bit = hwcap_bits.pacg },
    .{ .feature = .gcs, .bit = hwcap_bits.gcs },
    .{ .feature = .cmpbr, .bit = hwcap_bits.cmpbr },
    .{ .feature = .fprcvt, .bit = hwcap_bits.fprcvt },
    .{ .feature = .f8mm8, .bit = hwcap_bits.f8mm8 },
    .{ .feature = .f8mm4, .bit = hwcap_bits.f8mm4 },
    .{ .feature = .sve_f16mm, .bit = hwcap_bits.sve_f16mm },
    .{ .feature = .sve_eltperm, .bit = hwcap_bits.sve_eltperm },
    .{ .feature = .sve_aes2, .bit = hwcap_bits.sve_aes2 },
    .{ .feature = .sve_bfscale, .bit = hwcap_bits.sve_bfscale },
    .{ .feature = .sve2p2, .bit = hwcap_bits.sve2p2 },
    .{ .feature = .sme2p2, .bit = hwcap_bits.sme2p2 },
    .{ .feature = .sme_sbitperm, .bit = hwcap_bits.sme_sbitperm },
    .{ .feature = .sme_aes, .bit = hwcap_bits.sme_aes },
    .{ .feature = .sme_sfexpa, .bit = hwcap_bits.sme_sfexpa },
    .{ .feature = .sme_stmop, .bit = hwcap_bits.sme_stmop },
    .{ .feature = .sme_smop4, .bit = hwcap_bits.sme_smop4 },
};

const hwcap2_features = [_]struct { feature: Feature, bit: usize }{
    .{ .feature = .dcpodp, .bit = hwcap2_bits.dcpodp },
    .{ .feature = .sve2, .bit = hwcap2_bits.sve2 },
    .{ .feature = .sveaes, .bit = hwcap2_bits.sveaes },
    .{ .feature = .svepmull, .bit = hwcap2_bits.svepmull },
    .{ .feature = .svebitperm, .bit = hwcap2_bits.svebitperm },
    .{ .feature = .svesha3, .bit = hwcap2_bits.svesha3 },
    .{ .feature = .svesm4, .bit = hwcap2_bits.svesm4 },
    .{ .feature = .flagm2, .bit = hwcap2_bits.flagm2 },
    .{ .feature = .frint, .bit = hwcap2_bits.frint },
    .{ .feature = .svei8mm, .bit = hwcap2_bits.svei8mm },
    .{ .feature = .svef32mm, .bit = hwcap2_bits.svef32mm },
    .{ .feature = .svef64mm, .bit = hwcap2_bits.svef64mm },
    .{ .feature = .svebf16, .bit = hwcap2_bits.svebf16 },
    .{ .feature = .i8mm, .bit = hwcap2_bits.i8mm },
    .{ .feature = .bf16, .bit = hwcap2_bits.bf16 },
    .{ .feature = .dgh, .bit = hwcap2_bits.dgh },
    .{ .feature = .rng, .bit = hwcap2_bits.rng },
    .{ .feature = .bti, .bit = hwcap2_bits.bti },
    .{ .feature = .mte, .bit = hwcap2_bits.mte },
    .{ .feature = .ecv, .bit = hwcap2_bits.ecv },
    .{ .feature = .afp, .bit = hwcap2_bits.afp },
    .{ .feature = .rpres, .bit = hwcap2_bits.rpres },
    .{ .feature = .mte3, .bit = hwcap2_bits.mte3 },
    .{ .feature = .sme, .bit = hwcap2_bits.sme },
    .{ .feature = .sme_i16i64, .bit = hwcap2_bits.sme_i16i64 },
    .{ .feature = .sme_f64f64, .bit = hwcap2_bits.sme_f64f64 },
    .{ .feature = .sme_i8i32, .bit = hwcap2_bits.sme_i8i32 },
    .{ .feature = .sme_f16f32, .bit = hwcap2_bits.sme_f16f32 },
    .{ .feature = .sme_b16f32, .bit = hwcap2_bits.sme_b16f32 },
    .{ .feature = .sme_f32f32, .bit = hwcap2_bits.sme_f32f32 },
    .{ .feature = .sme_fa64, .bit = hwcap2_bits.sme_fa64 },
    .{ .feature = .wfxt, .bit = hwcap2_bits.wfxt },
    .{ .feature = .ebf16, .bit = hwcap2_bits.ebf16 },
    .{ .feature = .sve_ebf16, .bit = hwcap2_bits.sve_ebf16 },
    .{ .feature = .cssc, .bit = hwcap2_bits.cssc },
    .{ .feature = .rprfm, .bit = hwcap2_bits.rprfm },
    .{ .feature = .sve2p1, .bit = hwcap2_bits.sve2p1 },
    .{ .feature = .sme2, .bit = hwcap2_bits.sme2 },
    .{ .feature = .sme2p1, .bit = hwcap2_bits.sme2p1 },
    .{ .feature = .sme_i16i32, .bit = hwcap2_bits.sme_i16i32 },
    .{ .feature = .sme_bi32i32, .bit = hwcap2_bits.sme_bi32i32 },
    .{ .feature = .sme_b16b16, .bit = hwcap2_bits.sme_b16b16 },
    .{ .feature = .sme_f16f16, .bit = hwcap2_bits.sme_f16f16 },
    .{ .feature = .mops, .bit = hwcap2_bits.mops },
    .{ .feature = .hbc, .bit = hwcap2_bits.hbc },
    .{ .feature = .sve_b16b16, .bit = hwcap2_bits.sve_b16b16 },
    .{ .feature = .lrcpc3, .bit = hwcap2_bits.lrcpc3 },
    .{ .feature = .lse128, .bit = hwcap2_bits.lse128 },
    .{ .feature = .fpmr, .bit = hwcap2_bits.fpmr },
    .{ .feature = .lut, .bit = hwcap2_bits.lut },
    .{ .feature = .faminmax, .bit = hwcap2_bits.faminmax },
    .{ .feature = .f8cvt, .bit = hwcap2_bits.f8cvt },
    .{ .feature = .f8fma, .bit = hwcap2_bits.f8fma },
    .{ .feature = .f8dp4, .bit = hwcap2_bits.f8dp4 },
    .{ .feature = .f8dp2, .bit = hwcap2_bits.f8dp2 },
    .{ .feature = .f8e4m3, .bit = hwcap2_bits.f8e4m3 },
    .{ .feature = .f8e5m2, .bit = hwcap2_bits.f8e5m2 },
    .{ .feature = .sme_lutv2, .bit = hwcap2_bits.sme_lutv2 },
    .{ .feature = .sme_f8f16, .bit = hwcap2_bits.sme_f8f16 },
    .{ .feature = .sme_f8f32, .bit = hwcap2_bits.sme_f8f32 },
    .{ .feature = .sme_sf8fma, .bit = hwcap2_bits.sme_sf8fma },
    .{ .feature = .sme_sf8dp4, .bit = hwcap2_bits.sme_sf8dp4 },
    .{ .feature = .sme_sf8dp2, .bit = hwcap2_bits.sme_sf8dp2 },
    .{ .feature = .poe, .bit = hwcap2_bits.poe },
};

const hwcap3_features = [_]struct { feature: Feature, bit: usize }{
    .{ .feature = .mte_far, .bit = hwcap3_bits.mte_far },
    .{ .feature = .mte_store_only, .bit = hwcap3_bits.mte_store_only },
    .{ .feature = .lsfe, .bit = hwcap3_bits.lsfe },
    .{ .feature = .ls64, .bit = hwcap3_bits.ls64 },
    .{ .feature = .sve_b16mm, .bit = hwcap3_bits.sve_b16mm },
    .{ .feature = .sve2p3, .bit = hwcap3_bits.sve2p3 },
    .{ .feature = .sme_lut6, .bit = hwcap3_bits.sme_lut6 },
    .{ .feature = .sme2p3, .bit = hwcap3_bits.sme2p3 },
    .{ .feature = .f16mm, .bit = hwcap3_bits.f16mm },
    .{ .feature = .f16f32dot, .bit = hwcap3_bits.f16f32dot },
    .{ .feature = .f16f32mm, .bit = hwcap3_bits.f16f32mm },
    .{ .feature = .sve_lut6, .bit = hwcap3_bits.sve_lut6 },
};

fn decodeLinux(hwcap: usize, hwcap2: usize, hwcap3: usize, sve_bytes: ?u16) Info {
    var features: std.EnumSet(Feature) = .empty;
    for (hwcap_features) |entry| {
        if (hwcap & entry.bit != 0) features.insert(entry.feature);
    }
    for (hwcap2_features) |entry| {
        if (hwcap2 & entry.bit != 0) features.insert(entry.feature);
    }
    for (hwcap3_features) |entry| {
        if (hwcap3 & entry.bit != 0) features.insert(entry.feature);
    }
    return .{
        .features = features,
        .implementer = null,
        .part = null,
        .sve_bytes = if (hwcap & hwcap_bits.sve != 0) sve_bytes else null,
    };
}

fn readSveBytes() ?u16 {
    if (comptime builtin.cpu.arch != .aarch64) return null;
    const bytes: u64 = asm volatile (
        \\.arch_extension sve
        \\ cntb %[ret]
        : [ret] "=r" (-> u64),
    );
    if (bytes == 0 or bytes > 256) return null;
    return @intCast(bytes);
}

fn armHwcap() usize {
    return armGetauxval(std.elf.AT.HWCAP);
}

fn armHwcap2() usize {
    return armGetauxval(std.elf.AT.HWCAP2);
}

fn armHwcap3() usize {
    return armGetauxval(std.elf.AT.HWCAP3);
}

fn armGetauxval(kind: usize) usize {
    if (comptime builtin.os.tag != .linux) return 0;
    if (builtin.link_libc) return std.c.getauxval(kind);
    if (std.os.linux.elf_aux_maybe) |auxv| {
        var i: usize = 0;
        while (auxv[i].a_type != std.elf.AT.NULL) : (i += 1) {
            if (auxv[i].a_type == kind) return auxv[i].a_un.a_val;
        }
    }
    // A static library can be compiled without the startup code that fills
    // elf_aux_maybe. Read the same entries from /proc/self/auxv.
    return auxvFromProc(kind) orelse 0;
}

fn auxvFromProc(kind: usize) ?usize {
    const fd = std.os.linux.open("/proc/self/auxv", .{ .CLOEXEC = true }, 0);
    if (std.os.linux.errno(fd) != .SUCCESS) return null;
    defer _ = std.os.linux.close(@intCast(fd));
    const Entry = std.elf.Auxv;
    var buf: [512]u8 = undefined;
    var fill: usize = 0;
    while (true) {
        const got = std.os.linux.read(@intCast(fd), buf[fill..].ptr, buf.len - fill);
        if (std.os.linux.errno(got) != .SUCCESS) return null;
        if (got == 0) return null;
        fill += got;
        var i: usize = 0;
        while (i + @sizeOf(Entry) <= fill) : (i += @sizeOf(Entry)) {
            const entry = std.mem.bytesToValue(Entry, buf[i..][0..@sizeOf(Entry)]);
            if (entry.a_type == std.elf.AT.NULL) return null;
            if (entry.a_type == kind) return entry.a_un.a_val;
        }
        if (i != 0) {
            @memmove(buf[0 .. fill - i], buf[i..fill]);
            fill -= i;
        }
        if (fill == buf.len) return null;
    }
}

fn darwinSysctlBool(name: [*:0]const u8) bool {
    if (comptime builtin.os.tag != .macos) return false;
    var value: c_int = 0;
    var len: usize = @sizeOf(c_int);
    return std.c.sysctlbyname(name, &value, &len, null, 0) == 0 and value != 0;
}

const MacosFacts = struct {
    aes: bool = false,
    pmull: bool = false,
    sha3: bool = false,
    sha512: bool = false,
    dit: bool = false,
    sb: bool = false,
    sme: bool = false,
};

fn decodeMacosFacts(facts: MacosFacts) Info {
    var features: std.EnumSet(Feature) = .empty;
    features.insert(.neon);
    if (facts.aes) features.insert(.aes);
    if (facts.pmull) features.insert(.pmull);
    if (facts.sha3) features.insert(.sha3);
    if (facts.sha512) features.insert(.sha512);
    if (facts.dit) features.insert(.dit);
    if (facts.sb) features.insert(.sb);
    if (facts.sme) features.insert(.sme);
    return .{ .features = features, .implementer = null, .part = null, .sve_bytes = null };
}

fn decodeMacos() Info {
    return decodeMacosFacts(.{
        .aes = darwinSysctlBool("hw.optional.arm.FEAT_AES"),
        .pmull = darwinSysctlBool("hw.optional.arm.FEAT_PMULL"),
        .sha3 = darwinSysctlBool("hw.optional.arm.FEAT_SHA3") or
            darwinSysctlBool("hw.optional.armv8_2_sha3"),
        .sha512 = darwinSysctlBool("hw.optional.arm.FEAT_SHA512") or
            darwinSysctlBool("hw.optional.armv8_2_sha512"),
        .dit = darwinSysctlBool("hw.optional.arm.FEAT_DIT"),
        .sb = darwinSysctlBool("hw.optional.arm.FEAT_SB"),
        .sme = darwinSysctlBool("hw.optional.arm.FEAT_SME"),
    });
}

/// Maps a runtime feature to the LLVM target feature used to compile a level.
/// Features with no LLVM spelling return null and cannot appear in a level.
pub fn targetFeature(feature: Feature) ?std.Target.aarch64.Feature {
    return switch (feature) {
        .neon => .neon,
        .aes, .pmull => .aes,
        .sha1, .sha2 => .sha2,
        .crc32 => .crc,
        .atomics => .lse,
        .fphp, .asimdhp => .fullfp16,
        .asimdrdm => .rdm,
        .jscvt => .jsconv,
        .fcma => .complxnum,
        .lrcpc => .rcpc,
        .sha3, .sha512 => .sha3,
        .sm4 => .sm4,
        .asimddp => .dotprod,
        .sve => .sve,
        .sve2 => .sve2,
        .sve2p1 => .sve2p1,
        .sve2p2 => .sve2p2,
        .sve2p3 => .sve2p3,
        .sveaes, .svepmull => .sve_aes,
        .svebitperm => .sve_bitperm,
        .svesha3 => .sve_sha3,
        .svesm4 => .sve_sm4,
        .i8mm => .i8mm,
        .bf16 => .bf16,
        .rng => .rand,
        .bti => .bti,
        .mte => .mte,
        .ecv => .ecv,
        .sme => .sme,
        .sme2 => .sme2,
        .sme2p1 => .sme2p1,
        .sme2p2 => .sme2p2,
        .mops => .mops,
        .hbc => .hbc,
        .lrcpc3 => .rcpc3,
        .lse128 => .lse128,
        .faminmax => .faminmax,
        .lut => .lut,
        .poe => .poe2,
        .sve_aes2 => .sve_aes2,
        .sve_bfscale => .sve_bfscale,
        .sve_b16b16 => .sve_b16b16,
        .sme_b16b16 => .sme_b16b16,
        .dit => .dit,
        .flagm => .flagm,
        .ssbs => .ssbs,
        .sb => .sb,
        .paca, .pacg => .pauth,
        .gcs => .gcs,
        .asimdfhm => .fp16fml,
        .cmpbr => .cmpbr,
        .fprcvt => .fprcvt,
        .sme_i16i64 => .sme_i16i64,
        .sme_f64f64 => .sme_f64f64,
        .sme_fa64 => .sme_fa64,
        .wfxt => .wfxt,
        .cssc => .cssc,
        .sme_f16f16 => .sme_f16f16,
        .sme_lutv2 => .sme_lutv2,
        .sme_f8f16 => .sme_f8f16,
        .sme_f8f32 => .sme_f8f32,
        .lsfe => .lsfe,
        .ls64 => .ls64,
        .sve_b16mm => .sve_b16mm,
        .sme2p3 => .sme2p3,
        .f16mm => .f16mm,
        .f16f32dot => .f16f32dot,
        .f16f32mm => .f16f32mm,
        else => null,
    };
}

pub const baseline: Level = .{
    .id = "baseline",
    .model = &std.Target.aarch64.cpu.generic,
    .add = &.{},
    .need = &.{.neon},
    .min_sve_bytes = 0,
};
pub const crypto: Level = .{
    .id = "crypto",
    .model = &std.Target.aarch64.cpu.generic,
    .add = &.{ .aes, .pmull, .sha1, .sha2 },
    .need = &.{ .aes, .pmull, .sha1, .sha2 },
    .min_sve_bytes = 0,
};
pub const sve: Level = .{
    .id = "sve",
    .model = &std.Target.aarch64.cpu.generic,
    .add = &.{.sve},
    .need = &.{.sve},
    .min_sve_bytes = 16,
};
pub const sve2: Level = .{
    .id = "sve2",
    .model = &std.Target.aarch64.cpu.generic,
    .add = &.{.sve2},
    .need = &.{ .sve, .sve2 },
    .min_sve_bytes = 16,
};

/// The standard aarch64 levels, best first.
pub const levels = [_]Level{ sve2, sve, crypto, baseline };

test "decodeLinux maps HWCAP and HWCAP2 bits" {
    const info = decodeLinux(
        hwcap_bits.asimd | hwcap_bits.aes | hwcap_bits.pmull | hwcap_bits.sha3,
        hwcap2_bits.sve2,
        0,
        null,
    );
    try testing.expect(info.has(.neon));
    try testing.expect(info.has(.aes));
    try testing.expect(info.has(.pmull));
    try testing.expect(info.has(.sha3));
    try testing.expect(info.has(.sve2));
    try testing.expect(!info.has(.sha512));
    try testing.expect(!info.has(.sve));
    try testing.expect(info.sve_bytes == null);
}

test "decodeMacosFacts maps DIT, SB, and SME" {
    const info = decodeMacosFacts(.{ .aes = true, .dit = true, .sb = true, .sme = true });
    try testing.expect(info.has(.neon));
    try testing.expect(info.has(.aes));
    try testing.expect(info.has(.dit));
    try testing.expect(info.has(.sb));
    try testing.expect(info.has(.sme));
    try testing.expect(!info.has(.sha3));
}

test "decodeLinux maps HWCAP3" {
    const info = decodeLinux(0, 0, hwcap3_bits.ls64 | hwcap3_bits.f16mm, null);
    try testing.expect(info.has(.ls64));
    try testing.expect(info.has(.f16mm));
    try testing.expect(!info.has(.neon));
}

test "SVE vector length gates selection" {
    const wide = [_]Level{.{
        .id = "sve-wide",
        .model = &std.Target.aarch64.cpu.generic,
        .add = &.{.sve},
        .need = &.{.sve},
        .min_sve_bytes = 32,
    }};
    const info: Info = .{
        .features = .initOne(.sve),
        .implementer = null,
        .part = null,
        .sve_bytes = 16,
    };
    try testing.expect(info.select(&wide) == null);
    var bigger = info;
    bigger.sve_bytes = 32;
    try testing.expectEqualStrings("sve-wide", bigger.select(&wide).?.id);
}

test "actual host detection agrees with its feature bits" {
    if (comptime builtin.cpu.arch != .aarch64 or builtin.os.tag != .linux) return error.SkipZigTest;
    const info = detect();
    try testing.expect(info.has(.neon));
    if (info.has(.sve)) {
        const bytes = info.sve_bytes orelse return error.TestUnexpectedResult;
        try testing.expect(bytes >= 16 and bytes <= 256 and bytes % 16 == 0);
    }
}

test "standard levels select by feature and vector length" {
    const crypto_hwcap = hwcap_bits.aes | hwcap_bits.pmull | hwcap_bits.sha1 | hwcap_bits.sha2;
    var info = decodeLinux(crypto_hwcap, 0, 0, null);
    try testing.expectEqualStrings("crypto", info.select(&levels).?.id);
    info = decodeLinux(hwcap_bits.sve, hwcap2_bits.sve2, 0, 16);
    try testing.expectEqualStrings("sve2", info.select(&levels).?.id);
    info = decodeLinux(hwcap_bits.sve, hwcap2_bits.sve2, 0, 32);
    try testing.expectEqualStrings("sve2", info.select(&levels).?.id);
    info = decodeLinux(0, 0, 0, null);
    try testing.expect(info.select(&levels) == null);
}

test "detect returns the same cached value" {
    try testing.expectEqual(detect(), detect());
}
