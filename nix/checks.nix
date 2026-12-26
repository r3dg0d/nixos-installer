# Example systems covering the profiles and hardware the installer produces,
# and the checks run on them. An `eval-*` check evaluates a complete system
# without building it, which is what CI can afford.
{ self, inputs, pkgs, lib, mkSystem }:

let
  # What the installer writes for one user on one machine, in miniature.
  machine = { user ? "alex", host ? "testbox", extra ? { }, fs ? "ext4" }: mkSystem {
    modules = [
      {
        networking.hostName = host;
        system.stateVersion = "26.11";
        nixpkgs.hostPlatform = "x86_64-linux";
        nixpkgs.config.allowUnfree = true;
        users.users.${user} = { isNormalUser = true; extraGroups = [ "wheel" "networkmanager" ]; };
        boot.loader.systemd-boot.enable = lib.mkDefault true;
        fileSystems."/" = { device = "/dev/disk/by-label/nixos"; fsType = fs; };
        fileSystems."/boot" = { device = "/dev/disk/by-label/BOOT"; fsType = "vfat"; };
      }
      extra
    ];
  };
  desktop = extra: { imports = [ extra ]; nixosInstaller.desktop = { enable = true; user = lib.mkDefault "alex"; }; };

  systems = {
    minimal = machine { };
    desktop = machine { extra = desktop { }; };
    desktop-btrfs = machine { fs = "btrfs"; extra = desktop { services.btrfs.autoScrub.enable = true; }; };
    desktop-other-user = machine {
      user = "maria_2";
      host = "wohnzimmer-pc";
      extra = desktop {
        nixosInstaller.desktop.user = "maria_2";
        nixosInstaller.desktop.terminal = "foot";
        time.timeZone = "Europe/Berlin";
        i18n.defaultLocale = "de_DE.UTF-8";
        services.xserver.xkb.layout = "de";
        console.useXkbConfig = true;
      };
    };
    desktop-intel = machine { extra = desktop { nixosInstaller.graphics.vendors = [ "intel" ]; }; };
    desktop-amd = machine { extra = desktop { nixosInstaller.graphics.vendors = [ "amd" ]; }; };
    desktop-nvidia = machine { extra = desktop { nixosInstaller.graphics.vendors = [ "nvidia" ]; }; };
    desktop-nvidia-legacy = machine {
      extra = desktop {
        nixosInstaller.graphics = { vendors = [ "nvidia" ]; nvidia = { branch = "legacy_580"; open = false; }; };
      };
    };
    laptop-hybrid = machine {
      extra = desktop {
        nixosInstaller.graphics = {
          vendors = [ "intel" "nvidia" ];
          nvidia.prime = { enable = true; nvidiaBusId = "PCI:1@0:0:0"; integratedBusId = "PCI:0@0:2:0"; };
        };
      };
    };
    desktop-vm = machine {
      extra = desktop { nixosInstaller.graphics = { vendors = [ "virtual" ]; virtualisation = "qemu"; }; };
    };
    workstation = machine {
      extra = desktop {
        nixosInstaller.apps.categories = [ "development" "creative" "communication" "productivity" ];
      };
    };
    everything = machine {
      extra = desktop {
        nixosInstaller.apps.categories = lib.attrNames (lib.importJSON ../data/categories.json);
      };
    };
  };

  evaluates = name: system: pkgs.runCommand "eval-${name}" { } ''
    echo ${builtins.unsafeDiscardStringContext system.config.system.build.toplevel.drvPath} > $out
  '';

  # Properties that have to hold for the evaluated systems.
  cfg = name: systems.${name}.config;
  hm = name: user: (cfg name).home-manager.users.${user};
  names = name: map lib.getName (cfg name).environment.systemPackages;
  assertions = {
    "minimal has no desktop" =
      !(cfg "minimal").programs.niri.enable && !(cfg "minimal").services.displayManager.sddm.enable;
    "desktop has niri, iNiR, SDDM and NiriCapture" =
      let c = cfg "desktop"; in
      c.programs.niri.enable && c.programs.inir.enable && c.services.displayManager.sddm.enable
      && c.programs.niricapture.enable && c.services.displayManager.defaultSession == "niri";
    "the login screen is ii-pixel" = (cfg "desktop").services.displayManager.sddm.theme == "ii-pixel";
    "iNiR carries the recorder patch" =
      lib.any (p: lib.hasSuffix "inir-recorder-toggle.patch" "${p}") (cfg "desktop").programs.inir.package.patches;
    "iNiR keeps the seeded wallpaper on its first start" =
      lib.any (p: lib.hasSuffix "inir-keep-seeded-wallpaper.patch" "${p}") (cfg "desktop").programs.inir.package.patches;
    "iNiR installs its panels from the pinned catalogue" =
      let url = (cfg "desktop").systemd.user.services.inir.environment.INIR_HUB_SOURCES; in
      lib.hasPrefix builtins.storeDir url && (cfg "desktop").environment.sessionVariables.INIR_HUB_SOURCES == url;
    "Ghostty draws on the CPU in virtual machines, and only there" =
      let ghostty = n: lib.getName (lib.findFirst (p: lib.getName p == "ghostty") null (cfg n).environment.systemPackages); in
      ghostty "desktop" == "ghostty" && ghostty "desktop-vm" == "ghostty"
      && systems.desktop.pkgs.ghostty.outPath != systems.desktop-vm.pkgs.ghostty.outPath;
    "iNiR is started by one unit, wanted by niri" =
      (cfg "desktop").systemd.user.services.inir.wantedBy == [ "niri.service" ];
    "no second shell or notification daemon" =
      lib.intersectLists [ "waybar" "mako" "fuzzel" "dunst" ] (names "desktop") == [ ];
    "NVIDIA only where it was asked for" =
      lib.all (n: !(lib.elem "nvidia" (cfg n).services.xserver.videoDrivers))
        [ "minimal" "desktop" "desktop-intel" "desktop-amd" "desktop-vm" "workstation" ];
    "legacy NVIDIA uses the closed module and its own branch" =
      let n = (cfg "desktop-nvidia-legacy").hardware.nvidia; in !n.open && lib.hasPrefix "580." n.package.version;
    "current NVIDIA uses the open module" = (cfg "desktop-nvidia").hardware.nvidia.open;
    "hybrid laptops offload" = (cfg "laptop-hybrid").hardware.nvidia.prime.offload.enable;
    "another user gets the desktop in their own home" =
      (hm "desktop-other-user" "maria_2").home.homeDirectory == "/home/maria_2";
    "no trace of the workstation's user" =
      lib.all (n: !((cfg n).users.users ? r3dg0d)) (lib.attrNames systems);
    "home.stateVersion follows system.stateVersion" =
      (hm "desktop" "alex").home.stateVersion == (cfg "desktop").system.stateVersion;
    "niri and iNiR settings are not store links" =
      let files = lib.attrNames (hm "desktop" "alex").xdg.configFile; in
      lib.all (f: !(lib.hasPrefix "niri" f) && !(lib.hasPrefix "inir" f)) files;
    "no SSH server by default" = !(cfg "desktop").services.openssh.enable;
  };
  failed = lib.attrNames (lib.filterAttrs (_: ok: !ok) assertions);

  source = lib.cleanSource ../.;
in
{
  inherit systems;

  checks = lib.mapAttrs' (name: s: lib.nameValuePair "eval-${name}" (evaluates name s)) systems // {
    properties =
      if failed == [ ] then pkgs.writeText "properties" (lib.concatLines (lib.attrNames assertions))
      else throw "these properties do not hold:\n  - ${lib.concatStringsSep "\n  - " failed}";

    niri-config = pkgs.callPackage ./niri-config.nix { inherit (inputs) dotfiles; };
    niri-config-de = pkgs.callPackage ./niri-config.nix {
      inherit (inputs) dotfiles;
      terminal = "foot";
      layout = "de";
      variant = "nodeadkeys";
    };

    lint = pkgs.runCommand "lint" { nativeBuildInputs = with pkgs; [ shellcheck shfmt nixpkgs-fmt ]; } ''
      cd ${source}
      bash tests/lint.sh
      touch $out
    '';

    scripts = pkgs.runCommand "script-tests"
      { nativeBuildInputs = with pkgs; [ bats parallel jq git util-linux python3 procps ]; } ''
      cp -r ${source} src && chmod -R u+w src && cd src
      patchShebangs --build . >/dev/null
      export HOME=$TMPDIR
      bats --jobs "''${NIX_BUILD_CORES:-1}" tests/*.bats
      touch $out
    '';
  };
}
