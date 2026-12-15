# AGENTS.md

Working notes for AI coding agents in baskingspot/arch.

## What this is

Runtime CPU feature detection and per-level function dispatch for Zig. It is
incubating: unstable, with no promises about its API.

The package has four parts:

- `src/once.zig` is the atomic one-time cache used by both detectors: one
  caller initializes, racing callers wait on the ready load.
- `src/x86.zig` reads CPUID and XCR0 once and returns a
  `std.Target.Cpu.Feature.Set` with the x86 features the CPUID leaves
  describe. XCR0 gates AVX, AVX-512, AMX, and APX.
- `src/aarch64.zig` reads Linux HWCAP/HWCAP2 or macOS sysctls into an
  `EnumSet` of aarch64 features and records MIDR implementer and part on
  Linux.
- `src/level.zig` defines `Level` as data: `id`, `model`, `add`, and `need`.
  The standard x86-64 psABI levels are constants in `x86_64.levels`; a
  library can add its own levels, such as v4 plus AVX-512 extensions or a
  tuned CPU model.
- `src/root.zig` has `detect`, `install`, and `resolve`, and re-exports
  `Info`, `Level`, `x86_64`, `aarch64`, and `symbol`.
- `build.zig` has `addVariants` (one object per level) and `addResolved` (the
  generated module of function pointers, installed before `main`).

`src/internal.zig` and `src/wrapper.zig` are the per-variant object wrapper.
They export named `pub callconv(.c)` functions under level-suffixed hidden
symbols. With a manifest, `verify` compares each manifest function pointer
type against the kernel's actual function type at comptime, so a mismatch
fails the build instead of linking a wrong ABI.

`addResolved` embeds the caller's level list in the generated module, emits
an init entry in `.init_array` on ELF or `__DATA,__mod_init_func` on Mach-O,
and installs the selected pointers before `main`. The table starts at the
last (fallback) level, so a call before installation is correct. On targets
with no supported init section (non-x86 or COFF) the generated module
re-exports the source functions directly.

`test/lib` and `test/app` are the consumer fixture: a library that exposes a
generated `fast` module with a custom v4-ext level, and an app that imports
it. `test/bad-api` is a compile-fail fixture for a mismatched manifest.
`just test` builds the app for `x86_64-linux-musl`, runs it under qemu with
Nehalem, Westmere, Haswell, and Skylake-Server, and checks the bad manifest
fails.

The design and the open questions are in `docs/slop/dispatch.md`. The README
must not link that file.

## Environment

Zig 0.17, the current stable. The flake is the tool contract, from `baskingspot/nix`: `nix develop` provides Zig, `ziglint`, and the base tools, and nothing comes from the system PATH. The justfile is the command interface: `just test`, `just lint`, `just ci`. Run `just fmt` before you commit.

`build.zig.zon`'s `minimum_zig_version` names the release line, and the flake follows it with `zig.fromBuildZon`. A repo that must also build on the previous release imports that version too, gives it its own shell, and runs the suite there. Say which versions this repo supports here, in this paragraph, so there is one place to look.

## Rules

- Commit messages are one line, `area: summary`, and every commit is signed. Do not rewrite pushed history.
- Gate commands on their exit codes, and claim only what you ran.
- Format with `ziglint fmt`. `just lint` runs `ziglint`, `baskingspot-lint`, and the formatters.
- A dependency a user does not need is lazy. Call `b.lazyDependency`, and put every use that needs a value inside `if (dep) |d| { ... }`. The first configure pass returns null, and the build runner fetches the package after it. An unwrap outside that block panics, and it reads as a broken build script. A warm `zig-pkg` hides this, so check with `rm -rf zig-pkg .zig-cache && zig build test`.
- This repo's GitHub settings come from `baskingspot/.github`, with `just settings`. Do not change them by hand.
- To graduate the project, follow the `baskingspot-new-repo` skill: logos, a real README, and the audit passing.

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
