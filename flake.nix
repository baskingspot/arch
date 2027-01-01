{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    flake-parts.follows = "baskingspot/flake-parts";
    baskingspot = {
      url = "github:baskingspot/nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      # imports and inputsFrom below mirror each other. The toolchain is picked
      # once, from build.zig.zon: the floor names the release line, and the
      # newest patch in it is the compiler. A template is copied before `zig
      # init` writes the manifest, so `fallback` is the line to start from.
      imports = with inputs.baskingspot.flakeModules; [
        base
        shed
        docs
        (zig.fromBuildZon {
          file = ./build.zig.zon;
          fallback = "0.17";
        })
      ];

      perSystem =
        { pkgs, config, ... }:
        {
          devShells.default = pkgs.mkShell {
            inputsFrom = [
              config.devShells.base
              config.devShells.shed
              config.devShells.docs
              config.devShells.zig
            ];

            # qemu runs the x86_64 consumer fixture on an aarch64 host.
            # llvm-objdump reads x86_64 and aarch64 objects alike. wine runs
            # the Windows fixture where an x86_64 Linux host can use it.
            packages =
              with pkgs;
              [
                qemu
                llvmPackages.bintools-unwrapped
              ]
              ++ pkgs.lib.optionals (pkgs.stdenv.hostPlatform.system == "x86_64-linux") [
                pkgs.wine64
              ];
          };
        };
    };
}
