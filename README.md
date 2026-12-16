<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/static/logo-dark.svg">
    <img src="docs/static/logo.svg" alt="arch" height="48">
  </picture>
</h1>

Runtime CPU feature detection and per-level function dispatch for Zig.

A baseline binary can run AVX2 and AVX-512 kernels when the host has them. Zig 0.17 has no per-function target features, so arch compiles the same kernel once per CPU level as separate objects and installs the best one before `main`. Detection reads CPUID and XCR0 on x86-64, and HWCAP, HWCAP2, HWCAP3, or macOS sysctls on aarch64.

## What is in it

- [Detection](https://baskingspot.dev/arch/#detection): `arch.detect()` reads CPUID and XCR0 once; `arch.aarch64.detect()` reads Linux HWCAP or macOS sysctls, with the SVE vector length and MIDR fields.
- [Levels](https://baskingspot.dev/arch/#levels): a `Level` names a CPU model, extra features to compile with, the features a host needs, and an optional minimum SVE length.
- [Generated modules](https://baskingspot.dev/arch/#generated-modules): `addResolved` compiles one object per level, emits a typed module of function pointers, and installs the best level from `.init_array` or `__DATA,__mod_init_func`.
- [Dispatch policy](https://baskingspot.dev/arch/#dispatch-policy): `.dispatch = .auto` compiles directly for a native or named CPU and keeps the runtime table for a baseline target; `.runtime` and `.native` force the choice.
- [Limits](https://baskingspot.dev/arch/#limits): the generated boundary is C ABI, Windows COFF falls back to direct compilation, and SVE selection is vector-length gated.

Not implemented:

- Zig-signature functions: the generated module exports C-ABI functions; a Zig wrapper can forward slices and structs.
- Windows COFF init: the generated module re-exports the source directly on COFF.
- SVE vector code generation: `min_sve_bytes` selects a level, but Zig fixed vectors still lower to NEON.

## Install

```sh
zig fetch --save https://baskingspot.dev/arch/v0.1.0.tar.gz
```

In `build.zig`, import the build helper and point it at the kernel and manifest:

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

A consumer imports the generated module and calls its functions. The package builds with Zig 0.17.

## Documentation

- The [guide](https://baskingspot.dev/arch/) covers detection, levels, generated modules, dispatch policy, and limits, with examples.
- The [API reference](https://baskingspot.dev/arch/api/) documents every symbol.

## Work on it

Direnv loads the dev shell. `just ci` runs the unit tests, the qemu fixture matrix, the codegen and manifest audits, the linter, and the docs build. `just test` runs the same runtime checks without the docs build, and `just bench` measures the call overhead on the current host.

## License

MIT. See [`LICENSE`](LICENSE). The CPUID tables follow Zig's standard library; see [`THIRD_PARTY.md`](THIRD_PARTY.md). The logo files in `docs/static/` are baskingspot marks and are not covered by the MIT license. See [`docs/static/LICENSE`](docs/static/LICENSE).

## How it's made

Built with LLM assistance. [How, in detail](https://github.com/baskingspot/.github/blob/main/docs/AI.md).

<a href="https://github.com/baskingspot"><img src="https://raw.githubusercontent.com/baskingspot/.github/main/brand/assets/badge.svg" alt="baskingspot" height="24"></a>
