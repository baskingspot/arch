# arch

Runtime CPU feature detection and per-level function dispatch for Zig.

One baseline x86-64 binary can run AVX2 kernels on an AVX2 host and AVX-512
kernels on an AVX-512 host. Zig 0.17 has no per-function target features, so
arch compiles the same kernel once per CPU level as separate objects, then
picks the best one at startup.

This is incubating. The API will change, and it is not ready to depend on.

## What is in it

- `arch.detect()` reads CPUID and XCR0 once and returns a feature set.
- `arch.x86_64_levels` names the standard x86-64 levels and what each needs.
- `arch.addVariants()` compiles a kernel file once per level.
- `arch.addResolved()` generates a module of function pointers, typed by a
  small manifest, and installs the best level before `main`.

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

No `detect`, no `resolve`, and no arch dependency in the consumer.

## What works

x86-64 Linux ELF. The generated module installs from `.init_array`. Mach-O
and COFF section names are not wired. The table starts at the baseline
symbol, so a call before the init array runs, or on a target without one,
is correct and runs baseline.

aarch64 detection is next. SVE dispatch needs a vector-length design.

## Install

`zig fetch --save git+https://github.com/baskingspot/arch`

There is no tag yet. The package builds with Zig 0.17.1.

## Work on it

`nix develop` provides the toolchain. `just ci` runs the unit tests, the
consumer fixture under two qemu CPU models, and the linters.

## License

MIT. See `LICENSE`.
