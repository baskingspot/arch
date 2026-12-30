# Changelog

All notable changes to arch are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [0.2.0] - 2026-12-30

### Fixed

- `.dispatch = .auto` compiles directly when the target satisfies the first
  level's `need` set and the level has no nonzero `min_sve_bytes` gate.
  Runtime dispatch keeps a fallback below every SVE length-gated level.
  Explicit `.runtime` keeps its table when only the guaranteed level remains.
- x86 detection gates AVX10 and the SHA-512, SM3, and SM4 feature bits on the
  OS vector state, so feature dependencies cannot restore AVX or AVX-512
  features that XCR0 removed. macOS detection reads the DIT, SB, and SME
  sysctls.

### Added

- Windows COFF targets dispatch at runtime. The generated module installs its
  table from a TLS callback in `.CRT$XLB` before the entry point, and
  `addResolved` no longer re-exports the source directly on `x86_64-windows`.
  A build with no TLS directory, such as `-fsingle-threaded`, stays at the
  fallback level. `just test-windows` runs the fixture under wine, and
  `check-target x86_64-windows-gnu` checks the PE callback list.

- `addResolved` accepts Zig-signature manifest entries: a function type such
  as `pub const summarize = fn ([]const u8) types.Summary;` declares a kernel
  with a normal Zig signature. The generated module exposes a wrapper with
  the same signature, and variant objects export a word-ABI entry. Slice
  arguments and struct results cross without a C shim. The C-ABI pointer
  manifest path is unchanged. `arch.word` exposes `Slot`, `Packed`, `PackedAs`,
  `pack`, `packAs`, `unpack`, `unpackAs`, `localEntry`, `install`, and
  `resolve` for libraries that build their own table or keep utf's lazy slot. The `imports` option now reaches the manifest as well as the kernel,
  so a shared struct type can appear in both.

## [0.1.0] - 2026-12-16

### Fixed

- x86 detection avoids `memcpy` calls even in Debug builds. The feature
  dependency closure and `Info.has` read the feature set in place, so
  `detect()` stays safe inside a caller's own `memcpy` or `memset`.

### Added

- `addResolved` takes `.dispatch = .auto | .runtime | .native`. `.auto`
  compiles the source directly for a native or named CPU target and keeps the
  runtime table for baseline/generic targets; `.runtime` and `.native` force
  either mode. Generated modules export `dispatched`; direct modules have no
  variant objects or init entry, and `selected_level` is null. On the runtime
  path, levels already satisfied by the target CPU are not built.
  `arch.dispatchByDefault(target)` exposes the `.auto` rule.
- `addVariants` returns the compiled objects. `test/codegen` and its
  `check.py` audit emitted instructions against level `need` sets;
  `just test-codegen` runs it and `just test-codegen-negative` verifies it
  rejects a mismatched level.
- `test/static` links the generated module from a static library with
  `--gc-sections`; the init entry survives, the fallback runs before the
  constructor, and the selected level installs after startup. `test/runtime`
  checks aarch64 macOS detection on an Apple Silicon CI runner.
- `arch.detect()` reads CPUID and XCR0 and returns a runtime feature set. The
  first call initializes through an atomic state, so concurrent callers wait
  for one result. It returns `*const Info`.
- `arch.aarch64.detect()` reads Linux HWCAP/HWCAP2/HWCAP3 or macOS sysctls
  into an aarch64 feature set, records MIDR implementer and part on Linux,
  and reads the SVE vector length.
- `Level` is generic over the feature enum. `arch.x86_64.Level` and
  `arch.aarch64.Level` exist, and the standard aarch64 levels cover baseline,
  crypto, SVE, and SVE2. `min_sve_bytes` gates a level on the SVE vector
  length.
- `addVariants` and `addResolved` support x86-64 and aarch64 Linux levels;
  the generated module embeds the architecture's level type and dispatch.
  `addResolved` accepts `auto_init = false` to expose an explicit `init()`
  and keep the fallback table until the caller installs it.
- The fixture links two generated copies (`fast`, `fast2`) and checks a
  manual-init copy (`fast3`) runs the fallback before `init()` and the
  selected level after.
- x86-64 detection reads leaf 0xD, 0x14, 0x19, and 0x24 as well, covering
  xsaveopt/xsavec/xsaves, ptwrite, widekl, and AVX10.
- `Level` is now data: `id`, `model`, `add`, and `need`. A library can define
  its own tiers, including extra AVX-512 features and tuned CPU models.
  `x86_64_levels` remains the standard psABI list.
- Detection covers leaf 1, leaf 7 subleaves 0 and 1, and the extended leaves,
  including AVX-512 VBMI/VBMI2/BITALG/VPOPCNTDQ/GFNI and XCR0 state gating.
- `arch.addVariants()` compiles one kernel file once per level with the
  level's extra features.
- `arch.addResolved()` generates a module of resolved function pointers,
  embeds the caller's level list, and installs the best level from
  `.init_array` on ELF or `__DATA,__mod_init_func` on Mach-O. The fallback
  entry is installed first, so a call before initialization is safe.
  `x86_64.Level` no longer carries an unused `min_sve_bytes` field; that
  field belongs only to `aarch64.Level`.
- `arch.install()` and `arch.resolve()` accept custom level lists.
- The manifest is checked at build time: a missing function, a missing
  `callconv(.c)`, or a signature mismatch fails compilation. `test/bad-api`
  covers the mismatch.
- Non-x86 and COFF targets re-export the source functions directly instead
  of trying to compile x86-64 objects.
- On Linux without libc, aarch64 auxv lookup falls back to `/proc/self/auxv`
  so a static library sees the startup entries. Static libraries also keep
  the generated ELF init entry through a hidden anchor reference.
- `addResolved` derives a unique symbol prefix from the package identity when
  `prefix` is omitted. Safety panics in variant objects forward to the main
  module's handler, so Debug and ReleaseSafe builds do not link a copy of
  std's stack-trace machinery into every object.
