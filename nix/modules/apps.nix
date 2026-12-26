# Optional applications. `nixosInstaller.apps` is read from /etc/nixos/apps.json,
# which `nixos-apps` edits; nothing in here is needed by the desktop.
{ config, lib, pkgs, ... }:

let
  cfg = config.nixosInstaller.apps;
  on = category: lib.mkIf (lib.elem category cfg.categories);

  catalog = lib.importJSON ../../data/personal-tools.json;
  # Each tool is its own flake, pinned by revision and hash in the catalog.
  tool = name:
    let t = catalog.${name}; in
    (builtins.getFlake "github:${t.owner}/${t.repo}/${t.rev}?narHash=${t.narHash}").packages.${pkgs.stdenv.hostPlatform.system}.default;
  fontTools = lib.filter (name: catalog.${name}.kind == "font") cfg.tools;
  programs = lib.subtractLists fontTools cfg.tools;
in
{
  options.nixosInstaller.apps = {
    categories = lib.mkOption {
      type = lib.types.listOf (lib.types.enum (lib.attrNames (lib.importJSON ../../data/categories.json)));
      default = [ ];
      description = "Application categories to install.";
    };
    tools = lib.mkOption {
      type = lib.types.listOf (lib.types.enum (lib.attrNames catalog));
      default = [ ];
      description = "r3dg0d's own open-source tools to install (data/personal-tools.json).";
    };
  };

  config = lib.mkMerge [
    {
      environment.systemPackages = map tool programs;
      fonts.packages = map tool fontTools;
    }

    (on "development" {
      programs.direnv.enable = true;
      environment.systemPackages = with pkgs; [ gh jq nodejs_24 python3 vscodium nixpkgs-fmt nil ];
    })

    (on "creative" {
      programs.obs-studio = {
        enable = true;
        plugins = with pkgs.obs-studio-plugins; [ wlrobs obs-pipewire-audio-capture ];
      };
      environment.systemPackages = with pkgs; [ gimp krita inkscape blender ];
    })

    (on "gaming" {
      programs.steam.enable = true;
      programs.gamemode.enable = true;
      hardware.graphics.enable32Bit = true;
      environment.systemPackages = with pkgs; [ mangohud heroic prismlauncher protonup-qt ];
    })

    (on "vr" {
      services.wivrn = {
        enable = true;
        openFirewall = true; # the headset connects over the LAN on port 9757
      };
      programs.steam.enable = true;
      hardware.graphics.enable32Bit = true;
    })

    (on "communication" {
      environment.systemPackages = with pkgs; [ equibop thunderbird ];
    })

    (on "productivity" {
      services.flatpak.enable = true;
      environment.systemPackages = with pkgs; [ libreoffice qbittorrent ];
    })
  ];
}
