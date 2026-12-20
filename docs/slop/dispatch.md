# Runtime dispatch design

Status: 0.1.0, 2026-12-15; word ABI and Windows COFF, 2026-12-20.

## The constraint

Zig 0.17.1 has no per-function target features. `@setCpuFeature` is not a
builtin (`error: invalid builtin function`), issue #1018 is accepted and open
since 2018, and #37426 is a proposal. A compilation unit has one CPU, so a
baseline module cannot contain AVX2 code. ELF IFUNC is not exposed by Zig and
does not exist on Mach-O or COFF.

The mechanism is therefore fixed: compile the same source once per CPU level
as separate objects, link all of them, and choose one at runtime.

## What already existed

Two implementations in the org did this independently:

- `baskingspot/fastmem`: one object per CPU model, a CPUID table, a lazy
  pointer per operation, and small sizes kept inline. The design is in that
  repo's `docs/slop/runtime-dispatch.md`.
- `baskingspot/utf`: one object per ISA tier, a per-function slot named by
  `@src()`, and a word ABI. A dispatched call costs 0.87 ns over the kernel in
  place (`utf/docs/slop/results/calls-20261031.md`).

Both decode CPUID and XCR0, define levels, resolve lazily, pin a tier in
tests, and run a qemu matrix. This repo extracts the shared part.

## The shape

- `detect`: CPUID leaves 1, 7 (subleaves 0 and 1), and the extended leaves,
  gated by XCR0, into a `std.Target.Cpu.Feature.Set`, plus vendor, family,
  and model. No allocator, no `Io`, no memory calls; safe inside the first
  `memcpy`. `src/once.zig` initializes once through an atomic state; a racing
  caller waits for the initializer and reads the published value.
- `aarch64`: Linux HWCAP/HWCAP2/HWCAP3 or macOS sysctls into an `EnumSet` of
  aarch64 features, with MIDR implementer and part on Linux. SVE and SVE2
  levels select on the vector length read with `cntb`; a level with a
  nonzero `min_sve_bytes` is skipped unless the host's SVE vector length is
  at least that many bytes.
- `Level`: `id`, `model`, `add`, `need`, `min_sve_bytes`. `model` and `add`
  are what `build.zig` compiles with. `need` is the runtime gate; on aarch64
  `min_sve_bytes` also gates on the SVE vector length. `Level` is generic
  over the feature enum: `x86_64.Level` and `aarch64.Level`. Standard
  aarch64 levels are baseline, crypto, sve, and sve2. A library can add
  model rows without changing this package.
- `addVariants`: one wrapper object per level, each exporting every
  `pub callconv(.c)` function under `<prefix>_<level>_<name>` with hidden
  visibility, and every manifest word-ABI kernel as a C-ABI entry that takes
  six machine words and returns a packed result. Function sections let the
  linker drop kernels no call reaches.
- `addResolved`: a generated module with one public function-pointer variable
  per C-ABI API entry, or one public wrapper with the manifest signature per
  word-ABI entry. It embeds the caller's level list and installs the selected
  level from `.init_array` on ELF, `__DATA,__mod_init_func` on Mach-O, or a
  TLS callback in `.CRT$XLB` on Windows COFF before `main` for x86-64 and
  aarch64. `auto_init = false` skips the constructor and leaves the public
  `init()` to the caller; the table starts at the fallback level. On other
  targets, non-Windows COFF, or a Windows build with no TLS directory it
  re-exports the source functions directly.
- `word`: the word ABI lifted from utf: `Slot`, `EntryFn`, `Param`, `Return`,
  `Packed`, `PackedAs`, `pack`, `packAs`, `unpack`, `unpackAs`, `localEntry`,
  `install`, `resolve`, and `exportEntry`. A
  slice crosses as two words, a scalar as one, another struct by pointer, up
  to six words. Results are `void`, a word, a struct of up to two words, or
  the tight three-field struct utf uses for `ConvertResult`. A manifest
  function type selects this path; `build.zig` reads the manifest at
  configure time for each entry's calling convention and parameter count.
- `resolve` and `install`: the primitive under `addResolved`, for a library
  that wants its own table shape.

## The generated module

The library's `build.zig` calls `addResolved`. The generated module contains:

```zig
pub var sum: api.sum = @extern(api.sum, .{
    .name = "fast_baseline_sum",
    .visibility = .hidden,
});

fn install() callconv(.c) void {
    const chosen = arch.detect().select(&arch.x86_64_levels) orelse .baseline;
    arch.install(api.sum, &sum, &arch.x86_64_levels, "fast", "sum", chosen);
}

export var fast_init_entry: *const fn () callconv(.c) void
    linksection(".init_array") = &install;
```

The initial pointer is the baseline symbol, which is valid on every host. A
call before the init array runs, or on a target without one, is correct and
runs baseline. After install, a call is one indirect call through the global.

Zig's `_start` walks `__init_array_start` through `__init_array_end` before
`main` (`lib/zig/std/start.zig`), so Linux needs no libc and no explicit init
call. `@export` has no `.section` option in 0.17.1; the exported variable with
`linksection` is the working form.

On Windows COFF, the loader calls TLS callbacks from the PE TLS directory
before the entry point. Zig's bare Windows startup does not walk `.init_array`
or `.CRT$XCU`. The generated module emits a callback in `.CRT$XLB`; the
linker merges it between std's `.CRT$XLA` and `.CRT$XLZ` sentinels, and the
callback calls `init()` only for reason 1 (`DLL_PROCESS_ATTACH`). A build with
no TLS directory, such as `-fsingle-threaded`, stays at the fallback. `just
test-windows` runs the fixture under wine, and `test/windows/check_tls.py`
checks the callback list in the PE without running it.

The manifest is the cost:

```zig
pub const sum = *const fn ([*]const u8, usize) callconv(.c) u64;
pub const summarize = fn ([]const u8) types.Summary;
```

The first entry is a C-ABI function pointer and keeps the original
function-pointer variable. The second is a Zig function type and generates a
wrapper with the same signature; `arch.word` packs its arguments and result.
The generated module uses `api.sum` or `api.summarize`; the kernel's `pub fn`
must match. The variant wrapper compares `@TypeOf(source.name)` with the
manifest type at comptime (`internal.verify`), so a mismatch fails the build.
`test/bad-api` holds a compile-fail fixture for the check.

## Comptime specialization

Every variant is a full compilation for one level, so `builtin.cpu` and
everything derived from it differ per object. A comptime `if` on a feature
selects which branch is lowered; the other branch is not emitted, and private
functions referenced only from it are dropped.

The untaken branch is still semantically analyzed: `if (false)
nonexistent();` is a compile error. Alternate implementations may use
different algorithms and vector widths, but every name and type they mention
must exist on every level. Keep alternates private and export only the
boundary function.

The runtime `need` set is a promise the compiler does not check. If the
emitted branch uses a feature the level's `need` does not list, a host can
select that level and fault. A codegen audit is the defense.

## Limits

- No inlining into the caller. utf measured the loss on small kernels; fastmem
  keeps sizes up to 128 bytes inline for that reason.
- The C-ABI path needs a `callconv(.c)` shim for slices and structs. The word
  ABI removes the shim and packs arguments into at most six machine words;
  results are limited to the shapes in `src/word.zig`, and a vector by value
  still does not cross feature levels in 0.17.
- Every level compiles the source. Function sections save unreached functions,
  but a program that calls everything keeps every level.
- The generated table is `pub var`, so a caller can overwrite it. There is no
  read-only runtime-mutable global.
- `.init_array` covers Linux ELF. Mach-O uses `__DATA,__mod_init_func`.
  Windows COFF uses a TLS callback in `.CRT$XLB`; a build with no TLS
  directory falls back to the direct source module.
  Freestanding has no init array and stays at the fallback level.
- SVE dispatch is vector-length aware, but Zig fixed vectors still lower to
  NEON; an SVE kernel must use instructions or intrinsics that use scalable
  vectors. `min_sve_bytes` is the selection hook.
- On ELF, the generated init entry is a one-line `.S` file with an
  `.init_array` section, not a Zig `linksection` const. Zig 0.17.1 Debug
  gives those consts 16-byte alignment in a custom section, so multiple
  generated modules leave a null slot between entries and `_start` calls
  it. The assembler section packs entries at 8 bytes. Mach-O still uses the
  linksection variable.
- Two builds of the package in one link need distinct symbol prefixes.

## Next

- Switch utf to `arch.word` and delete its copy of the call, slot, and word
  ABI. The tier tables and per-tier pools stay in utf.
- Move more compile-time kernels onto `arch` once the runtime-dispatch
  tradeoff is settled.

## Dispatch overhead measurement

`just bench` runs `test/bench`, a 20-million-call loop comparing a direct
`noinline` C-ABI function, a plain function-pointer call, and a call through
a generated module. Measured 2026-12-15 on ReleaseFast `-Dcpu=baseline`:

```text
x86-64 CI runner:  direct=1.368ns plain=1.364ns generated=1.363ns
aarch64 CI runner: direct=1.517ns plain=1.573ns generated=1.757ns
Neoverse-V3 host:  direct=1.567ns plain=1.572ns generated=1.528ns
```

The generated call is a load and an indirect call. It holds parity on x86-64
and on the Neoverse-V3 host; the aarch64 CI runner reads 0.24 ns higher than
the direct call.
