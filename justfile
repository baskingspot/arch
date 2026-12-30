# arch: Runtime CPU feature detection and per-level function dispatch for Zig. `just --list` shows the recipes.
# AGENTS.md holds the working conventions.

[private]
default:
    @just --list

[doc("Unit tests, the generated module under the qemu CPU models, and the manifest checks")]
[group("test")]
test: test-consumer test-aarch64 test-modes test-dispatch test-static test-codegen test-codegen-negative test-negative test-cache
    zig build test --summary all

[doc("The generated module on aarch64 under qemu CPU models")]
[group("test")]
test-aarch64:
    cd test/app && zig build -Dtarget=aarch64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/app && qemu-aarch64 -cpu cortex-a72 ./zig-out/bin/arch-consumer > /tmp/arch-a72.out 2>&1 && grep -q '^selected=crypto tag=2 ' /tmp/arch-a72.out
    cd test/app && qemu-aarch64 -cpu max,sve=off ./zig-out/bin/arch-consumer > /tmp/arch-nosve.out 2>&1 && grep -q '^selected=crypto tag=2 ' /tmp/arch-nosve.out
    cd test/app && qemu-aarch64 -cpu max,sve-max-vq=1 ./zig-out/bin/arch-consumer > /tmp/arch-sve16.out 2>&1 && grep -q '^selected=sve2 tag=4 ' /tmp/arch-sve16.out
    cd test/app && qemu-aarch64 -cpu max,sve-max-vq=2 ./zig-out/bin/arch-consumer > /tmp/arch-sve32.out 2>&1 && grep -q '^selected=sve2-wide tag=4 ' /tmp/arch-sve32.out

[doc("Direct compilation for named and best-level targets, forced runtime dispatch, and filtered levels")]
[group("test")]
test-dispatch:
    cd test/app && zig build -Dcpu=native -Doptimize=ReleaseFast
    cd test/app && ./zig-out/bin/arch-consumer > /tmp/arch-native.out 2>&1 && grep -q '^selected=none .*dispatched=false$' /tmp/arch-native.out
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=haswell -Doptimize=ReleaseFast
    cd test/app && qemu-x86_64 -cpu Haswell ./zig-out/bin/arch-consumer > /tmp/arch-direct-x86.out 2>&1 && grep -q '^selected=none tag=3 .*dispatched=false$' /tmp/arch-direct-x86.out
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=haswell -Dlib_force_runtime=true -Doptimize=ReleaseFast
    cd test/app && qemu-x86_64 -cpu Haswell ./zig-out/bin/arch-consumer > /tmp/arch-runtime-x86.out 2>&1 && grep -q '^selected=v3 tag=3 .*dispatched=true$' /tmp/arch-runtime-x86.out
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=x86_64_v3 -Doptimize=ReleaseFast
    cd test/app && qemu-x86_64 -cpu Haswell ./zig-out/bin/arch-consumer > /tmp/arch-v3-target.out 2>&1 && grep -q '^selected=v3 tag=3 sum=5050 expected=5050 second_tag=3 second_sum=5050 before_tag=3 before_sum=5050 before_null=true after_tag=3 after_sum=5050 dispatched=true$' /tmp/arch-v3-target.out
    cd test/app && zig build -Dtarget=x86_64-linux-musl -Dcpu=x86_64_v3+aes -Dlib_sha_levels=true -Doptimize=ReleaseFast
    cd test/app && qemu-x86_64 -cpu Haswell ./zig-out/bin/arch-consumer > /tmp/arch-v3-no-sha.out 2>&1 && grep -q '^selected=baseline tag=1 sum=5050 expected=5050 second_tag=1 second_sum=5050 before_tag=1 before_sum=5050 before_null=true after_tag=1 after_sum=5050 dispatched=true$' /tmp/arch-v3-no-sha.out
    cd test/app && zig build -Dtarget=aarch64-linux-musl -Dcpu=generic+aes+sha2+lse -Dlib_sha_levels=true -Doptimize=ReleaseFast
    cd test/app && qemu-aarch64 -cpu max ./zig-out/bin/arch-consumer > /tmp/arch-best-arm.out 2>&1 && grep -q '^selected=none tag=2 sum=5050 expected=5050 second_tag=2 second_sum=5050 before_tag=2 before_sum=5050 before_null=true after_tag=2 after_sum=5050 dispatched=false$' /tmp/arch-best-arm.out
    cd test/app && grep -q '^word_before_tier=2 word_before_total=5050 word_before_null=true word_after_tier=2 word_after_total=5050 word_tier=2 word_dispatched=false$' /tmp/arch-best-arm.out
    cd test/app && zig build -Dtarget=aarch64-linux-musl -Dcpu=generic+aes+sha2+lse -Dlib_sha_levels=true -Dlib_force_runtime=true -Doptimize=ReleaseFast
    cd test/app && qemu-aarch64 -cpu max ./zig-out/bin/arch-consumer > /tmp/arch-best-runtime-arm.out 2>&1 && grep -q '^selected=sha2 tag=1 sum=5050 expected=5050 second_tag=1 second_sum=5050 before_tag=1 before_sum=5050 before_null=true after_tag=1 after_sum=5050 dispatched=true$' /tmp/arch-best-runtime-arm.out
    cd test/app && grep -q '^word_before_tier=1 word_before_total=5050 word_before_null=true word_after_tier=1 word_after_total=5050 word_tier=1 word_dispatched=true$' /tmp/arch-best-runtime-arm.out
    cd test/app && zig build -Dtarget=aarch64-linux-musl -Dcpu=generic+sve2 -Doptimize=ReleaseFast
    cd test/app && qemu-aarch64 -cpu max,sve-max-vq=1 ./zig-out/bin/arch-consumer > /tmp/arch-target-sve16.out 2>&1 && grep -q '^selected=sve2 tag=4 sum=5050 expected=5050 second_tag=4 second_sum=5050 before_tag=1 before_sum=5050 before_null=true after_tag=4 after_sum=5050 dispatched=true$' /tmp/arch-target-sve16.out
    cd test/app && qemu-aarch64 -cpu max,sve-max-vq=2 ./zig-out/bin/arch-consumer > /tmp/arch-target-sve32.out 2>&1 && grep -q '^selected=sve2-wide tag=4 sum=5050 expected=5050 second_tag=4 second_sum=5050 before_tag=1 before_sum=5050 before_null=true after_tag=4 after_sum=5050 dispatched=true$' /tmp/arch-target-sve32.out
    cd test/app && zig build -Dtarget=aarch64-linux-musl -Dcpu=cortex_a72 -Doptimize=ReleaseFast
    cd test/app && qemu-aarch64 -cpu cortex-a72 ./zig-out/bin/arch-consumer > /tmp/arch-direct-arm.out 2>&1 && grep -q '^selected=none tag=2 .*dispatched=false$' /tmp/arch-direct-arm.out
    cd test/app && zig build -Dtarget=aarch64-linux-musl -Dcpu=cortex_a72 -Dlib_force_runtime=true -Doptimize=ReleaseFast
    cd test/app && qemu-aarch64 -cpu cortex-a72 ./zig-out/bin/arch-consumer > /tmp/arch-runtime-arm.out 2>&1 && grep -q '^selected=crypto tag=2 .*dispatched=true$' /tmp/arch-runtime-arm.out

[doc("The generated module in a static library with --gc-sections and a pre-constructor probe")]
[group("test")]
test-static:
    cd test/static && zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/static && qemu-x86_64 -cpu Haswell ./zig-out/bin/static-app > /tmp/arch-static-x86.out 2>&1 && grep -q '^pre_tag=1 pre_selected=false pre_sum=5050 post_tag=3 selected=true sum=5050$' /tmp/arch-static-x86.out
    cd test/static && zig build -Dtarget=aarch64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/static && qemu-aarch64 -cpu cortex-a72 ./zig-out/bin/static-app > /tmp/arch-static-arm.out 2>&1 && grep -q '^pre_tag=1 pre_selected=false pre_sum=5050 post_tag=2 selected=true sum=5050$' /tmp/arch-static-arm.out

[doc("Audit emitted instructions of the generated variant objects against each level need set")]
[group("test")]
test-codegen:
    rm -rf test/codegen/zig-out
    cd test/codegen && zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast
    python3 test/codegen/check.py test/codegen/zig-out/manifest.txt
    rm -rf test/codegen/zig-out
    cd test/codegen && zig build -Dtarget=aarch64-linux-musl -Dcpu=baseline -Doptimize=ReleaseFast
    python3 test/codegen/check.py test/codegen/zig-out/manifest.txt

[doc("The codegen audit must reject a level that emits an instruction outside its need set")]
[group("test")]
test-codegen-negative:
    rm -rf test/codegen/zig-out
    @sh -c 'cd test/codegen && zig build -Dtarget=x86_64-linux-musl -Dcpu=baseline -Dbad=true -Doptimize=ReleaseFast >/dev/null 2>&1 && ! python3 check.py zig-out/manifest.txt'
    rm -rf test/codegen/zig-out
    @sh -c 'cd test/codegen && zig build -Dtarget=aarch64-linux-musl -Dcpu=baseline -Dbad=true -Doptimize=ReleaseFast >/dev/null 2>&1 && ! python3 check.py zig-out/manifest.txt'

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

[doc("Unit tests and the aarch64-macos detection fixture on a native macOS runner")]
[group("test")]
test-macos:
    zig build test --summary all
    cd test/runtime && zig build -Doptimize=ReleaseFast
    cd test/runtime && ./zig-out/bin/arch-runtime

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
    cd test/static && zig build -Dtarget={{ TARGET }} -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/runtime && zig build -Dtarget={{ TARGET }} -Dcpu=baseline -Doptimize=ReleaseFast
    @sh -c 'case "{{ TARGET }}" in *windows*) python3 test/windows/check_tls.py test/app/zig-out/bin/arch-consumer.exe 2; python3 test/windows/check_tls.py test/static/zig-out/bin/static-app.exe 1;; esac'

[doc("Build the Windows fixture and run it under wine")]
[group("test")]
test-windows:
    cd test/app && zig build -Dtarget=x86_64-windows-gnu -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/app && rm -rf zig-out/wine && WINEPREFIX=$PWD/zig-out/wine WINEDEBUG=-all wine ./zig-out/bin/arch-consumer.exe > zig-out/arch-win.out 2>&1
    cd test/app && grep -q '^selected=.*dispatched=true$' zig-out/arch-win.out
    cd test/app && grep -q '^word_before_tier=1 word_before_total=5050 word_before_null=true word_after_tier=[0-9]* word_after_total=5050 word_tier=[0-9]* word_dispatched=true$' zig-out/arch-win.out
    cd test/app && ! grep -q '^error: ' zig-out/arch-win.out
    cd test/static && zig build -Dtarget=x86_64-windows-gnu -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/static && rm -rf zig-out/wine && WINEPREFIX=$PWD/zig-out/wine WINEDEBUG=-all wine ./zig-out/bin/static-app.exe > zig-out/arch-win-static.out 2>&1
    cd test/static && grep -q 'selected=true sum=5050$' zig-out/arch-win-static.out
    cd test/static && ! grep -q '^error: ' zig-out/arch-win-static.out

[doc("Measure direct, plain-pointer, and generated-pointer call overhead on this host")]
[group("bench")]
bench:
    cd test/bench && zig build -Dcpu=baseline -Doptimize=ReleaseFast
    cd test/bench && ./zig-out/bin/arch-bench

[private]
api:
    docgen --root src/root.zig --title arch --repo-url https://github.com/baskingspot/arch --rev main --format json --out docs/data

[doc("Build the site into zig-out/site/arch/: the guide (Zola, from docs/) and the docgen JSON rendered by the theme api.html")]
[group("docs")]
doc: api
    baskingspot-docs build arch

[doc("Edit the guide with live reload (http://127.0.0.1:1111)")]
[group("docs")]
guide: api
    baskingspot-docs serve arch

[doc("Deploy the rendered site to Cloudflare as an assets-only Worker (config in wrangler.jsonc). Needs CLOUDFLARE_API_TOKEN in the environment, plus CLOUDFLARE_ACCOUNT_ID if the token can see more than one account")]
[group("docs")]
doc-deploy: doc
    wrangler deploy

[doc("Lint Zig, Nix, Markdown, the workflows, and this justfile: ziglint, baskingspot-lint, ziglint fmt, nix fmt, oxfmt, actionlint, zizmor, and just --fmt")]
[group("lint")]
lint:
    ziglint
    baskingspot-lint src test
    ziglint fmt --check src test build.zig build.zig.zon
    nix fmt -- --ci
    oxfmt --check README.md AGENTS.md docs/content docs/config.toml wrangler.jsonc .github
    actionlint
    zizmor .
    just --fmt --check

[doc("Format everything lint checks")]
[group("lint")]
fmt:
    ziglint fmt src test build.zig build.zig.zon
    nix fmt
    oxfmt README.md AGENTS.md docs/content docs/config.toml wrangler.jsonc .github
    just --fmt

[doc("Everything CI runs")]
[group("ci")]
ci: test lint doc
