# arch

Runtime CPU feature detection and per-level function dispatch for Zig.

One baseline x86-64 binary can run AVX2 kernels on an AVX2 host and AVX-512
kernels on an AVX-512 host. Zig 0.17 has no per-function target features, so
arch compiles the same kernel once per CPU level as separate objects, then
picks the best one at startup.

This is incubating. The API will change, and it is not ready to depend on.

## What is in it

- `arch.detect()` reads x86-64 CPUID and XCR0 once and returns a feature set;
  `arch.aarch64.detect()` reads Linux HWCAP/HWCAP2/HWCAP3 or macOS sysctls
  once, with the SVE vector length.
- `arch.x86_64.levels` and `arch.aarch64.levels` name the standard levels
  and what each needs; a level can also require a minimum SVE vector length.
- `arch.addVariants()` compiles a kernel file once per level.
- `arch.addResolved()` generates a module of function pointers, typed by a
  small manifest, and installs the best level before `main`.

`Level` is data: an id, a CPU model, extra features to compile with, the
features a host must have to run the level, and an optional minimum SVE
vector length in bytes. The standard x86-64 levels are `arch.x86_64.levels`;
the standard aarch64 levels are `arch.aarch64.levels`. A library can add its
own list, such as v4 plus AVX-512 extensions or an SVE kernel that needs a
wider vector.

The exported function is the C boundary. The work stays in normal Zig:

```zig
pub fn sum(bytes: [*]const u8, len: usize) callconv(.c) u64 {
    return sumImpl(bytes, len);
}

fn sumImpl(bytes: [*]const u8, len: usize) u64 {
    // @Vector(Width, u8), where Width follows builtin.cpu
}
```

The library's `build.zig` registers the generated module:

```zig
const arch = @import("arch");
const dep = b.dependency("arch", .{});

_ = arch.addResolved(b, dep, .{
    .name = "fast",
    .target = target,
    .optimize = optimize,
    .source = b.path("src/kernels.zig"),
    .api = b.path("src/api.zig"),
    .names = &.{"sum"},
    .levels = &arch.x86_64_levels,
    .prefix = "fast",
});
```

A consumer imports it and calls it:

```zig
const fast = @import("fast");
const total = fast.sum(bytes.ptr, bytes.len);
```

No `detect`, no `resolve`, and no arch dependency in the consumer. `prefix`
is optional; when omitted, the generated symbol prefix is derived from the
package identity so two copies in one link do not collide.

## What works

x86-64 and aarch64 on Linux ELF; x86-64 and aarch64 on macOS Mach-O. The
generated module installs the selected level from `.init_array` or
`__DATA,__mod_init_func`. The table starts at the fallback symbol, so a call
before installation, or on a target with no init section, is correct and
runs the fallback level. On other targets and COFF the generated module
calls the source directly.

x86-64 detection reads CPUID leaves 1, 7 (both subleaves), 0xD, 0x14, 0x19,
0x24, and the extended leaves, gated by XCR0, and runs once through an atomic
state. aarch64 detection reads Linux HWCAP/HWCAP2/HWCAP3 or macOS sysctls,
exposes the feature set, MIDR implementer/part, and SVE vector length, and
also runs once. aarch64 levels select by feature set and SVE vector length.

## Install

`zig fetch --save git+https://github.com/baskingspot/arch`

There is no tag yet. The package builds with Zig 0.17.1.

## Work on it

`nix develop` provides the toolchain. `just ci` runs the unit tests, the
consumer fixture under the qemu CPU models, the compile-fail manifest check,
and the linters. `just bench` measures the call overhead on the host.

## License

MIT. See `LICENSE`. The CPUID tables follow Zig's standard library; see
[`THIRD_PARTY.md`](THIRD_PARTY.md).
