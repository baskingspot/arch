+++
title = "arch"
+++

Runtime CPU feature detection and per-level function dispatch for Zig.

A baseline x86-64 or aarch64 binary can run the best kernel the host supports. Zig 0.17 has no per-function target features, so arch compiles the same kernel once per CPU level as separate objects and installs the best one before `main`. Detection reads CPUID and XCR0 on x86-64, and HWCAP, HWCAP2, HWCAP3, or macOS sysctls on aarch64.

- [Detection](#detection): read CPU features once through `arch.detect()` or `arch.aarch64.detect()`, with the SVE length and MIDR fields.
- [Levels](#levels): describe a CPU model, extra features, host requirements, and optional SVE length with `Level`.
- [Generated modules](#generated-modules): compile one object per level with `addResolved` or `addVariants`, and install the best pointer or word-ABI entry before `main`.
- [Dispatch policy](#dispatch-policy): choose direct compilation for a named CPU or the runtime table for a baseline target.
- [Limits](#limits): what the word ABI, COFF, and SVE selection do not cover.

The [API reference](api/) documents every symbol.

# Getting started

## Install

```sh
zig fetch --save https://baskingspot.dev/arch/v0.1.0.tar.gz
```

`arch` builds with Zig 0.17.

## Write the kernel

A manifest entry is a pointer to a C-ABI function or a Zig function type. In the C-ABI form, keep the work in a normal Zig function and let a `callconv(.c)` shim call it. The kernel file is compiled once per level, so `builtin.cpu` reflects the level's model and features.

```zig
const builtin = @import("builtin");

pub fn sum(bytes: [*]const u8, len: usize) callconv(.c) u64 {
    return sumImpl(bytes[0..len]);
}

const Width = if (builtin.cpu.arch == .x86_64 and
    builtin.cpu.has(.x86, .avx512bw))
    64
else if (builtin.cpu.arch == .x86_64 and builtin.cpu.has(.x86, .avx2))
    32
else
    16;

fn sumImpl(bytes: []const u8) u64 {
    const V = @Vector(Width, u8);
    var total: u64 = 0;
    var i: usize = 0;
    while (i + Width <= bytes.len) : (i += Width) {
        const v: V = bytes[i..][0..Width].*;
        total += @reduce(.Add, @as(@Vector(Width, u32), @intCast(v)));
    }
    while (i < bytes.len) : (i += 1) total += bytes[i];
    return total;
}
```

The manifest is the type of each exported name:

```zig
pub const sum = *const fn ([*]const u8, usize) callconv(.c) u64;
```

## Zig-signature kernels

A manifest entry that is a function type declares a word-ABI kernel. The kernel keeps a normal Zig signature, and the generated module exposes a wrapper with the same signature. No C shim is necessary.

```zig
const types = @import("types");

pub fn summarize(bytes: []const u8) types.Summary {
    var total: u64 = 0;
    for (bytes) |b| total += b;
    return .{ .tier = 1, .total = total };
}
```

```zig
const types = @import("types");

pub const summarize = fn ([]const u8) types.Summary;
```

Arguments cross the object boundary as up to six machine words. Slices, pointers, integers, enums, bools, and packed structs travel as words. Other structs travel by pointer. Results are `void`, a word, a struct of up to two word fields, or a struct of an enum of a byte and two `usize` fields. A signature outside these shapes fails at compile time.

The `imports` option provides modules to the kernel source and the manifest. A shared type must come from one module, so define it in an imported file and use the same import in the kernel and the manifest.

`arch.word` exposes `Slot`, `EntryFn`, `Packed`, `pack`, and `unpack` for a library that builds its own table or keeps an out-of-line helper. `localEntry` makes an in-unit entry for a tier with no exported object, and `PackedAs` selects the tight or three-word result form explicitly.

## Add the module

The library's `build.zig` compiles the variants and generates a module. The consumer imports that module and calls its functions directly.

```zig
const arch = @import("arch");
const arch_dep = b.dependency("arch", .{ .target = target, .optimize = optimize });

const fast = arch.addResolved(b, arch_dep, .{
    .name = "fast",
    .target = target,
    .optimize = optimize,
    .source = b.path("src/kernels.zig"),
    .api = b.path("src/api.zig"),
    .names = &.{"sum"},
    .levels = &arch.x86_64_levels,
});
```

```zig
const fast = @import("fast");
const total = fast.sum(bytes.ptr, bytes.len);
```

No detection call, no resolve call, and no arch dependency reaches the consumer. The consumer imports `fast`, not `arch`.

# Detection

`arch.x86_64.detect()` reads CPUID leaves 1, 7 (both subleaves), 0xD, 0x14, 0x19, 0x24, and the extended leaves, gated by XCR0. `arch.detect()` is the same function. `arch.aarch64.detect()` reads Linux HWCAP, HWCAP2, and HWCAP3, or macOS `sysctl` values, and returns the SVE vector length and MIDR implementer and part when Linux exposes them.

Both return a `*const Info` cached behind an atomic once state. The first caller initializes; concurrent callers wait and read the published value. `detectUncached()` returns a fresh value. Detection makes no memory calls, so it can run inside an early startup hook or a caller's own `memcpy`.

```zig
const x86 = arch.x86_64.detect();
if (x86.has(.avx2)) {
    // run the AVX2 path
}

const arm = arch.aarch64.detect();
if (arm.has(.sve) and arm.has(.sve2)) {
    const bytes = arm.sve_bytes orelse 0;
}
```

`Info.has(feature)` tests one feature, and `Info.hasAll(features)` tests a slice. x86 `Info` carries the CPUID vendor, family, model, and feature set. aarch64 `Info` carries the feature set, `implementer`, `part`, and `sve_bytes`.

# Levels

A level is data. For x86-64, `arch.x86_64.Level` has these fields:

- `id`: the identifier in symbol names and `selected_level`.
- `model`: the CPU model used to compile the level's object.
- `add`: features enabled beyond the model.
- `need`: features a host must have to run the object.

`arch.aarch64.Level` adds `min_sve_bytes`. A value of zero places no vector-length requirement; a nonzero value requires the detected SVE length to be at least that many bytes.

The standard x86-64 levels are `arch.x86_64.levels`, best first: `v4`, `v3`, `v2`, `baseline`. The standard aarch64 levels are `arch.aarch64.levels`, best first: `sve2`, `sve`, `crypto`, `baseline`. A library can define its own list, such as an AVX-512 level with the extensions its kernel uses:

```zig
const levels = [_]arch.x86_64.Level{
    .{
        .id = "v4-ext",
        .model = &std.Target.x86.cpu.x86_64_v4,
        .add = &.{.avx512vbmi},
        .need = &.{ .avx512f, .avx512vbmi },
    },
    arch.x86_64.baseline,
};
```

List levels best first. `Info.select(&levels)` returns the first level whose `need` the host has and whose `min_sve_bytes` fits. The last level is the fallback that runs when no earlier level matches. Every feature the emitted code can use belongs in `need`; the codegen audit checks a level object's instructions against it.

# Generated modules

`addResolved` compiles the kernel source once per level, writes a module of typed function pointers, and installs the selected pointer before `main`. Its options are:

- `name`: the module name a library exposes to its consumers.
- `target` and `optimize`: the consumer build target and mode.
- `source`: the kernel file, compiled once per level.
- `api`: the manifest file with one C-ABI function-pointer type or Zig function type per exported name.
- `names`: the exported function names.
- `levels`: the level list, best first.
- `prefix`: optional symbol prefix; when omitted, arch derives one from the package identity.
- `imports`: extra modules the kernel source and the manifest import.
- `pic`: position-independent code setting.
- `auto_init`: false skips the constructor and exposes `init()` for callers that need the conventional startup order.
- `dispatch`: `.auto`, `.runtime`, or `.native`; see the next chapter.

`addVariants` is the lower-level helper. It compiles one object per level and returns the object list. It does not generate the function-pointer module.

The generated module exposes `dispatched`, `selected_level`, and `init()`. On the runtime path, `dispatched` is true, `selected_level` holds the chosen level after initialization, and each function starts at the fallback level. A call before installation returns the right result from the fallback. On ELF the init entry lives in `.init_array`; on Mach-O it lives in `__DATA,__mod_init_func`. On Windows the generated module installs from a TLS callback in `.CRT$XLB`, which the loader calls before the entry point with reason 1. A generated module in a static library exports a hidden anchor so the archive pulls the init entry in. On Linux without libc, aarch64 detection falls back to `/proc/self/auxv` when the static library's compilation did not include the startup code that fills `std.os.linux.elf_aux_maybe`.

Two builds of a package in one link need distinct prefixes. The derived prefix includes the package identity, and an explicit `prefix` keeps the symbols distinct when two generated modules share a library.

# Dispatch policy

`addResolved` takes `.dispatch`:

- `.auto` compiles directly for a native or named CPU target. It also compiles directly when the target satisfies the first level's `need` set and has no nonzero `min_sve_bytes` gate. Other targets build the runtime table.
- `.runtime` always builds the level objects and the runtime table.
- `.native` always compiles the source directly for the target CPU.

A consumer chooses a named CPU with the target option, such as `-Dcpu=haswell` or `-Dcpu=neoverse_v2`, or chooses the host with `-Dcpu=native`. The library needs no consumer-specific switch. In direct mode there are no variant objects and no init entry: `dispatched` is false, `selected_level` is null, and `init()` does nothing. A library that wants its own build option can call `arch.dispatchByDefault(target)` for the target-class choice. `addResolved` applies the first-level check separately.

On the runtime path, arch drops levels below the highest fallback whose `need` set the target satisfies. A level with a nonzero `min_sve_bytes` cannot end the search, because the target carries no SVE vector length. For example, a `-Dcpu=x86_64_v3` build does not compile the baseline or v2 objects. A level object still compiles the whole source for its model. Function sections drop kernels a program never calls.

# Limits

- Word-ABI kernels accept up to six machine words of arguments and limited result shapes. See [Zig-signature kernels](#zig-signature-kernels). A C-ABI manifest entry still requires a `callconv(.c)` shim.
- Calls through a generated module go through a pointer and cannot inline into the caller. Small kernels should keep their small-size paths inline and dispatch only the large path.
- Every level compiles the source. A program that calls every function keeps every level's code.
- The generated table is a `pub var`. A caller can overwrite it; there is no read-only mutable global.
- `.init_array` covers Linux ELF, `__DATA,__mod_init_func` covers Mach-O, and `.CRT$XLB` covers Windows COFF. A Windows build with no TLS directory, such as `-fsingle-threaded`, has no init hook and stays at the fallback level. Freestanding targets have no init section and stay at the fallback level.
- `min_sve_bytes` gates selection, but Zig fixed vectors still lower to NEON. An SVE kernel must use instructions or intrinsics that use scalable vectors.
