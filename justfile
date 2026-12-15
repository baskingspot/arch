# arch: Runtime CPU feature detection and per-level function dispatch for Zig. `just --list` shows the recipes.
# AGENTS.md holds the working conventions.

[private]
default:
    @just --list

[doc("Unit tests, the generated module under the qemu CPU models, and the manifest checks")]
[group("test")]
test: test-consumer test-aarch64 test-modes test-negative test-cache
    zig build test --summary all

[doc("The generated module on aarch64 under qemu CPU models")]
[group("test")]
test-aarch64:
    cd test/app && zig build -Dtarget=aarch64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/app && qemu-aarch64 -cpu cortex-a72 ./zig-out/bin/arch-consumer > /tmp/arch-a72.out 2>&1 && grep -q '^selected=crypto tag=2 ' /tmp/arch-a72.out
    cd test/app && qemu-aarch64 -cpu max,sve=off ./zig-out/bin/arch-consumer > /tmp/arch-nosve.out 2>&1 && grep -q '^selected=crypto tag=2 ' /tmp/arch-nosve.out
    cd test/app && qemu-aarch64 -cpu max,sve-max-vq=1 ./zig-out/bin/arch-consumer > /tmp/arch-sve16.out 2>&1 && grep -q '^selected=sve2 tag=4 ' /tmp/arch-sve16.out
    cd test/app && qemu-aarch64 -cpu max,sve-max-vq=2 ./zig-out/bin/arch-consumer > /tmp/arch-sve32.out 2>&1 && grep -q '^selected=sve2-wide tag=4 ' /tmp/arch-sve32.out

[doc("The consumer fixture in Debug and ReleaseSafe")]
[group("test")]
test-modes:
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=Debug
    cd test/app && qemu-x86_64 -cpu Haswell ./zig-out/bin/arch-consumer > /tmp/arch-debug.out 2>&1 && grep -q '^selected=v3 ' /tmp/arch-debug.out
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseSafe
    cd test/app && qemu-x86_64 -cpu Haswell ./zig-out/bin/arch-consumer > /tmp/arch-safe.out 2>&1 && grep -q '^selected=v3 ' /tmp/arch-safe.out

[doc("Build scripts must declare every file they read")]
[group("test")]
test-cache:
    zig build check --cache-poison=disallowed
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline --cache-poison=disallowed

[doc("Unit tests only, for hosts with no qemu")]
[group("test")]
test-unit:
    zig build test --summary all

[doc("A manifest whose signature differs from the kernel must fail the build")]
[group("test")]
test-negative:
    @sh -c 'cd test/bad-api && ! zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline > /tmp/arch-bad-api.out 2>&1'

[doc("Build the consumer fixture and check the selected level under qemu")]
[group("test")]
test-consumer:
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/app && qemu-x86_64 -cpu Nehalem ./zig-out/bin/arch-consumer > /tmp/arch-nehalem.out 2>&1 && grep -q '^selected=v2 tag=2 ' /tmp/arch-nehalem.out
    cd test/app && qemu-x86_64 -cpu Westmere ./zig-out/bin/arch-consumer > /tmp/arch-westmere.out 2>&1 && grep -q '^selected=v2 tag=2 ' /tmp/arch-westmere.out
    cd test/app && qemu-x86_64 -cpu Haswell ./zig-out/bin/arch-consumer > /tmp/arch-haswell.out 2>&1 && grep -q '^selected=v3 tag=3 ' /tmp/arch-haswell.out
    cd test/app && qemu-x86_64 -cpu Skylake-Server ./zig-out/bin/arch-consumer > /tmp/arch-skylake.out 2>&1 && grep -q '^selected=v3 tag=3 ' /tmp/arch-skylake.out

[doc("Compile the tests and consumer fixture for TARGET without running them")]
[group("test")]
check-target TARGET:
    zig build check -Dtarget={{ TARGET }}
    cd test/app && zig build -Dtarget={{ TARGET }} -Dcpu=baseline -Doptimize=ReleaseFast

[doc("Measure direct, plain-pointer, and generated-pointer call overhead on this host")]
[group("bench")]
bench:
    cd test/bench && zig build -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/bench && ./zig-out/bin/arch-bench

[doc("Lint Zig, Nix, Markdown, the workflows, and this justfile: ziglint, baskingspot-lint, ziglint fmt, nix fmt, oxfmt, actionlint, zizmor, and just --fmt")]
[group("lint")]
lint:
    ziglint
    baskingspot-lint src test
    ziglint fmt --check src test build.zig build.zig.zon
    nix fmt -- --ci
    oxfmt --check README.md AGENTS.md .github
    actionlint
    zizmor .
    just --fmt --check

[doc("Format everything lint checks")]
[group("lint")]
fmt:
    ziglint fmt src test build.zig build.zig.zon
    nix fmt
    oxfmt README.md AGENTS.md .github
    just --fmt

[doc("Everything CI runs")]
[group("ci")]
ci: test lint
