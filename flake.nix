{
  description = "Cephalon Kronos - Open-source Warframe companion app";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, ... }:
  let
    forAllSystems = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-linux" ];
  in {
    packages = forAllSystems (system:
    let
      pkgs = nixpkgs.legacyPackages.${system};
    in {
      default = pkgs.callPackage ./nix/default.nix { inherit self; };
    });

    overlays.default = final: prev: {
      cephalon-kronos = self.packages.${final.stdenv.hostPlatform.system}.default;
    };

    nixosModules.default = { ... }: {
      imports = [ ./nix/module.nix ];
      nixpkgs.overlays = [ self.overlays.default ];
    };
  };
}
