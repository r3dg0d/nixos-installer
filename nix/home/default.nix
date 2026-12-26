# The user's side of the desktop: the dotfiles' Home Manager configuration with
# its workstation-only parts replaced.
#
# niri and iNiR settings are seeded once and then belong to the user: iNiR's
# Settings write to both, so neither can be a link into the read-only store.
{ inputs, desktop, xkb, stateVersion }:
{ config, lib, pkgs, ... }:

let
  inherit (inputs) dotfiles;
  upstream = import "${dotfiles}/home/home.nix" { inherit config lib pkgs; };

  # iNiR's first-run settings: its own defaults, then the dotfiles', then what
  # fits the programs installed here. Complete, because iNiR keeps this file as
  # it is instead of installing its defaults over it.
  inirSeed = lib.foldl' lib.recursiveUpdate (lib.importJSON "${inputs.inir}/defaults/config.json") [
    (lib.importJSON "${dotfiles}/home/inir-defaults.json")
    {
      apps = {
        browser = "firefox";
        terminal = desktop.terminal;
        pinned = [
          "org.gnome.Nautilus"
          "firefox"
          { ghostty = "com.mitchellh.ghostty"; alacritty = "Alacritty"; foot = "foot"; }.${desktop.terminal}
        ];
      };
      appearance.iconTheme = desktop.iconTheme;
      background.wallpaperPath = "${config.home.homeDirectory}/.local/share/wallpapers/iNiR/${baseNameOf wallpaper}";
      # iNiR is updated with the system, so its own update notices would mislead.
      shellUpdates.enabled = false;
      # Everything the welcome asks is set here. `inir welcome` still opens it.
      welcomeWizard.completed = true;
    }
  ];

  inherit (desktop) wallpaper;

  seed = pkgs.runCommand "desktop-seed" { } ''
    mkdir -p $out/inir
    cp -r ${pkgs.callPackage ../niri-config.nix {
      inherit dotfiles;
      inherit (desktop) terminal;
      inherit (xkb) layout variant;
    }} $out/niri
    cp ${pkgs.writeText "config.json" (builtins.toJSON inirSeed)} $out/inir/config.json
    cp ${../../bin/seed-desktop.sh} $out/seed-desktop.sh
  '';

  wallpapers = pkgs.runCommand "wallpapers" { } ''
    mkdir -p $out
    cp ${dotfiles}/home/wallpapers/* $out/
    chmod -R u+w $out
    cp ${wallpaper} $out/${lib.escapeShellArg (baseNameOf wallpaper)}
  '';
in
{
  home = {
    inherit stateVersion;
    pointerCursor = upstream.home.pointerCursor;

    activation.seedDesktop = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${pkgs.runtimeShell} ${seed}/seed-desktop.sh ${seed}
    '';
  };

  dconf.settings = lib.recursiveUpdate upstream.dconf.settings {
    "org/gnome/desktop/interface".icon-theme = desktop.iconTheme;
  };

  xdg.dataFile = builtins.removeAttrs upstream.xdg.dataFile [
    "wallpapers/iNiR"
    # Hiding mpv from the launcher would also drop it as the video player.
    "applications/mpv.desktop"
  ] // {
    "wallpapers/iNiR".source = wallpapers;
  };

  # Creates ~/Pictures, ~/Videos and the rest, where screenshots and recordings go.
  xdg.userDirs = {
    enable = true;
    createDirectories = true;
  };

  programs.ghostty = lib.mkIf (desktop.terminal == "ghostty") (upstream.programs.ghostty // {
    # mkDefault, so /etc/nixos/home.nix can change any single setting.
    settings = lib.mapAttrs (_: lib.mkDefault) upstream.programs.ghostty.settings;
  });
}
