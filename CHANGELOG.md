# Changelog

All notable changes to arch are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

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
- `arch.install()` and `arch.resolve()` accept custom level lists.
- The manifest is checked at build time: a missing function, a missing
  `callconv(.c)`, or a signature mismatch fails compilation. `test/bad-api`
  covers the mismatch.
- Non-x86 and COFF targets re-export the source functions directly instead
  of trying to compile x86-64 objects.
- `addResolved` derives a unique symbol prefix from the package identity when
  `prefix` is omitted. Safety panics in variant objects forward to the main
  module's handler, so Debug and ReleaseSafe builds do not link a copy of
  std's stack-trace machinery into every object.
