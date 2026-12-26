{ self, nixpkgs, home-manager, inir, niricapture, dotfiles, ... }@inputs:

let
  inherit (nixpkgs) lib;
  # iNiR ships its runtime (qs-rs) for x86_64 only, and nothing here has been
  # tested on aarch64, so x86_64 is the only system this flake claims.
  system = "x86_64-linux";
  pkgs = nixpkgs.legacyPackages.${system};

  desktopModule = {
    imports = [
      home-manager.nixosModules.home-manager
      inir.nixosModules.default
      niricapture.nixosModules.default
      (import ./modules { inherit inputs; })
    ];
  };

  # What /etc/nixos/flake.nix on an installed machine calls.
  mkSystem = { modules ? [ ], specialArgs ? { }, ... }:
    lib.nixosSystem {
      inherit specialArgs;
      modules = [ desktopModule ] ++ modules;
    };

  tests = import ./checks.nix { inherit self inputs pkgs lib mkSystem; };
in
{
  lib = { inherit mkSystem; };

  nixosModules.default = desktopModule;

  packages.${system} = import ./tools.nix { inherit pkgs; src = ../.; }
    // { niri-config = pkgs.callPackage ./niri-config.nix { inherit dotfiles; }; };

  # Example systems. `nix build .#nixosConfigurations.<name>.config.system.build.toplevel`
  nixosConfigurations = tests.systems;

  checks.${system} = tests.checks;

  devShells.${system}.default = pkgs.mkShellNoCC {
    packages = with pkgs; [ bats shellcheck shfmt nixpkgs-fmt jq qemu_kvm socat ];
  };

  formatter.${system} = pkgs.nixpkgs-fmt;
}
