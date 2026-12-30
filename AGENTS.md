# AGENTS.md

Working notes for AI coding agents in baskingspot/arch.

## What this is

Runtime CPU feature detection and per-level function dispatch for Zig.

The package has four parts:

- `src/once.zig` is the atomic one-time cache used by both detectors: one
  caller initializes, racing callers wait on the ready load. It is internal
  and not re-exported by `root.zig`; the initializer must not allocate or
  call `memcpy`, `memset`, or `memmove`.
- `src/x86.zig` reads CPUID and XCR0 once and returns a
  `std.Target.Cpu.Feature.Set` with the x86 features the CPUID leaves
  describe. XCR0 gates AVX, AVX-512, AMX, and APX.
- `src/aarch64.zig` reads Linux HWCAP/HWCAP2/HWCAP3 or macOS sysctls into an
  `EnumSet` of aarch64 features, records MIDR implementer and part on
  Linux, and reads the SVE vector length with `cntb`. Without libc it reads
  `std.os.linux.elf_aux_maybe`, then falls back to `/proc/self/auxv` so a
  static library sees the startup entries. It also holds the standard
  aarch64 levels (baseline, crypto, SVE, SVE2), and `select` applies
  `min_sve_bytes` to the vector length.
- `src/level.zig` defines x86-64 `Level` as data: `id`, `model`, `add`, and
  `need`. `arch.aarch64.Level` adds `min_sve_bytes`. The standard x86-64
  psABI levels are constants in `x86_64.levels`; a library can add its own
  levels, such as v4 plus AVX-512 extensions or a tuned CPU model.
- `src/word.zig` is the word ABI for Zig-signature kernels: `Slot`, `EntryFn`,
  `Param`, `Return`, `Packed`, `PackedAs`, `pack`, `packAs`, `unpack`,
  `unpackAs`, `localEntry`, `install`, `resolve`, and `exportEntry`. Arguments cross as up to six machine words under the C
  calling convention; results cross in registers. `root.zig` re-exports it
  as `arch.word`.
- `src/root.zig` has `detect`, `install`, `resolve`, and `word`, and
  re-exports `Info`, `Level`, `x86_64`, `aarch64`, and `symbol`. `Level` is
  generic over a feature enum; `arch.x86_64.Level` and
  `arch.aarch64.Level` are the two concrete types.
- `build.zig` has `addVariants` (one object per level; returns the objects)
  and `addResolved` (the generated module of function pointers or word-ABI
  wrappers, installed before `main`) for both x86-64 and aarch64. `addResolved` accepts
  `auto_init = false` to skip the constructor and expose `init()` for callers
  that need the conventional startup order, and `.dispatch = .auto |
  .runtime | .native` (default `.auto`). `.auto` compiles directly for a
  native or named CPU. It also compiles directly when the target satisfies
  the first level's `need` set and the level has no nonzero `min_sve_bytes`
  gate. Other targets build the runtime table. `.runtime` forces the table,
  and `.native` forces direct compilation. `dispatchByDefault(target)`
  exposes the target-class rule. On the runtime path, levels below the
  highest target-guaranteed fallback are skipped. A nonzero `min_sve_bytes`
  gate cannot end the fallback search. The generated module exports
  `dispatched` (true for a runtime table, false for direct).

`src/internal.zig` and `src/wrapper.zig` are the per-variant object wrapper.
They export named `pub callconv(.c)` functions under level-suffixed hidden
symbols. A manifest entry is a pointer to a C function for the C-ABI path or
a Zig function type for the word-ABI path (`root.zig`'s API manifest uses the
same split). With a manifest, `verify` compares each manifest type against
the kernel's actual function type at comptime, so a mismatch fails the build
instead of linking a wrong ABI. `build.zig` reads the manifest at configure
time to get the parameter count and calling convention of each word-ABI
entry; it declares the manifest as a configure dependency.

`addResolved` exposes each C-ABI entry as a public function-pointer variable,
as before. For each word entry it generates a slot and a public wrapper with
the manifest signature, so callers use the same call syntax in runtime and
direct builds. Variant objects compile the word entry in a fresh `arch`
module for the variant's target, so the inlined kernel uses the level's CPU
features. Direct modules call `internal.verify` only; it does not import
`word.zig`, which keeps the arch module graph to one copy of each file.

On ELF, `addResolved` writes the init entry as a generated `.S` file in
`.init_array`; Zig 0.17.1 Debug pads separate `linksection` globals to 16
bytes, which makes a null entry between modules. The generated module also
exports a hidden reference to the `.S` entry so a static-library archive
pulls it in, and `--gc-sections` keeps `.init_array`. Mach-O uses the Zig
`linksection("__DATA,__mod_init_func")` variable.

`addResolved` embeds the caller's level list in the generated module,
emits an init entry in `.init_array` on ELF, `__DATA,__mod_init_func` on
Mach-O, or a TLS callback in `.CRT$XLB` on Windows COFF, and installs the
selected pointers before `main`. It dispatches on x86-64 and aarch64 targets.
The Windows loader calls TLS callbacks before the entry point with reason 1
(`DLL_PROCESS_ATTACH`); the generated callback ignores other reasons. A bare
`-fsingle-threaded` Windows build has no TLS directory and stays at the
fallback. The table starts at the last (fallback) level, so a call before
installation is correct. On targets with no supported init section, or when
the target architecture does not match the level list, the generated module
re-exports the source functions directly.

`test/lib` and `test/app` are the consumer fixture: a library that exposes a
generated `fast` module with a custom x86-64 v4-ext level and custom aarch64
sve2-wide level, plus a second generated copy (`fast2`, derived prefix), a
manual-init copy (`fast3`, `auto_init = false`) that checks the fallback
before `init()`, and a word-ABI module (`word`) with a slice-taking,
struct-returning kernel whose fallback and selected tier the app checks.
`just test-dispatch` builds named-CPU and best-level direct modules, forced
runtime modules, filtered higher-target modules, and SVE length-gated
fallbacks. `test/static` links the generated module from a static library
into an executable with
`--gc-sections`; an earlier init-array probe checks the fallback before the
constructor and the main checks that the host's best level was installed.
`test/codegen` builds variant objects and installs them with a manifest;
`test/codegen/check.py` disassembles them with `llvm-objdump` and checks
emitted instructions against each level's `need` set. `just test-codegen`
runs the audit, and `just test-codegen-negative` builds levels whose `need`
omits an emitted feature and checks that the audit rejects them.
`test/windows/check_tls.py` checks a Windows PE has the expected TLS callback
list in an executable section; `just check-target x86_64-windows-gnu` runs it
after building the fixtures. `just test-windows` builds the Windows fixture
and runs it under `wine`, checking the installed level, fallback before
`init()`, and the static-library callback. `test/runtime` is the macOS aarch64
detection fixture. `just bench` builds `test/bench` and measures direct,
plain-pointer, and generated-pointer call overhead on the host. `test/bad-api`
is a compile-fail fixture for a mismatched manifest. `just test` runs the
x86-64 fixture under qemu with Nehalem, Westmere, Haswell, and Skylake-Server,
runs the aarch64 fixture under qemu with CPU feature and SVE vector-length
variants, runs the dispatch, static, codegen, and bad-manifest checks, and
checks the bad manifest fails.

The design and the open questions are in `docs/slop/dispatch.md`. The README
and the guide must not link that file. The site is in `docs/content/` and
`docs/config.toml`; `just api` writes `docs/data/api.json` from `src/root.zig`
and `just doc` builds the site. The build helpers in `build.zig` are not in the
generated API reference, so the guide documents them.

## Environment

Zig 0.17, the current stable. The flake is the tool contract, from `baskingspot/nix`: direnv loads the dev shell from `.envrc`, which provides Zig, `ziglint`, the docs tools, `qemu`, `llvm-objdump`, `wine` on x86_64 Linux, and the base tools, and nothing comes from the system PATH. The shell is already in it, so run commands directly. For another directory's dev shell, use `direnv exec <dir> <command>`. The justfile is the command interface: `just test`, `just lint`, `just doc`, `just ci`. Run `just fmt` before you commit.

`build.zig.zon`'s `minimum_zig_version` names the release line, and the flake follows it with `zig.fromBuildZon`. A repo that must also build on the previous release imports that version too, gives it its own shell, and runs the suite there. Say which versions this repo supports here, in this paragraph, so there is one place to look.

## Rules

- Commit messages are one line, `area: summary`, and every commit is signed. Do not rewrite pushed history.
- Gate commands on their exit codes, and claim only what you ran.
- Format with `ziglint fmt`. `just lint` runs `ziglint`, `baskingspot-lint`, and the formatters.
- A dependency a user does not need is lazy. Call `b.dependencyLazy`, and put every use that needs a value inside `if (dep) |d| { ... }`. The first configure pass returns null, and the build runner fetches the package after it. An unwrap outside that block panics, and it reads as a broken build script. A warm `zig-pkg` hides this, so check with `rm -rf zig-pkg .zig-cache && zig build test`.
- This repo's GitHub settings come from `baskingspot/.github`, with `just settings`. Do not change them by hand.

## Changelog

`CHANGELOG.md` is one file, Keep a Changelog format, newest first. Add a bullet
under `## [Unreleased]` in the same change that alters something a user can
notice: the public API, expected behavior, performance a benchmark row would
show, a supported backend, or the build requirements. Docs, CI, and internal
refactors do not need one unless they change how someone uses the package.

Write from the user's side: what changed, and what they must do about it. Name
the symbol, flag, or error. One line, under Added, Changed, Fixed, or Removed.

To release, run `release-prep.py VERSION` in the repo, with the script from
`baskingspot/.github`, review the diff, commit it signed, push, then
`gh workflow run release.yml -f version=X.Y.Z`. The prep moves the Unreleased
section into a dated heading, sets `.version` in `build.zig.zon`, and points the
install command at the tag. The workflow changes no files and creates no commit,
and it refuses a version the changelog does not carry. Do not tag by hand.
