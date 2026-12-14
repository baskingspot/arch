# arch: Runtime CPU feature detection and per-level function dispatch for Zig. `just --list` shows the recipes.
# AGENTS.md holds the working conventions.

[private]
default:
    @just --list

[doc("Unit tests, then the generated module under two qemu CPU models")]
[group("test")]
test: test-consumer
    zig build test --summary all

[doc("Build the consumer fixture and check that Nehalem selects v2 and Haswell selects v3")]
[group("test")]
test-consumer:
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/app && qemu-x86_64 -cpu Nehalem ./zig-out/bin/arch-consumer 2>&1 | grep -q 'selected=v2'
    cd test/app && qemu-x86_64 -cpu Haswell ./zig-out/bin/arch-consumer 2>&1 | grep -q 'selected=v3'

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
