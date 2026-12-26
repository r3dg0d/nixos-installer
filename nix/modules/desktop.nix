# The niri + iNiR + NiriCapture desktop. The configuration itself comes from
# the pinned dotfiles; this file parameterises it and adds what a machine that
# is not the dotfiles' own workstation still needs.
{ inputs }:
{ config, lib, pkgs, options, ... }@args:

let
  cfg = config.nixosInstaller.desktop;
  inherit (inputs) dotfiles;

  # The dotfiles' modules are plain functions that return configuration, so
  # they can be called with this user in place of the workstation's.
  fromDotfiles = path: import "${dotfiles}/${path}" (args // {
    inherit inputs;
    vars.user = cfg.user;
  });

  xkb = config.services.xserver.xkb;

  # The dotfiles' iNiR, which also keeps the settings from here on its first start.
  inirPackage = (fromDotfiles "modules/desktop/inir.nix").programs.inir.package.overrideAttrs (old: {
    patches = old.patches ++ [ ../patches/inir-keep-seeded-settings.patch ];
  });

  panels = pkgs.callPackage ../inir-hub.nix { src = inputs.inir-hub; inir = inirPackage; };
in
{
  options.nixosInstaller.desktop = {
    enable = lib.mkEnableOption "the niri desktop with the iNiR shell and NiriCapture";

    user = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Login name of the person who uses the desktop.";
    };

    terminal = lib.mkOption {
      type = lib.types.enum [ "ghostty" "alacritty" "foot" ];
      default = "ghostty";
      description = "Terminal opened by Mod+T and Mod+Return. Only Ghostty comes themed.";
    };

    ocrLanguages = lib.mkOption {
      type = with lib.types; listOf str;
      default = [ "eng" ];
      example = [ "eng" "deu" "jpn" ];
      apply = l: lib.unique ([ "eng" ] ++ l);
      description = ''
        Languages iNiR can read text from the screen in, by their Tesseract
        names. All but English are downloaded from GitHub when building, as
        the NixOS cache does not have them.
      '';
    };

    wallpaper = lib.mkOption {
      type = lib.types.path;
      default = "${dotfiles}/home/wallpapers/Basalt.png";
      defaultText = lib.literalMD "Basalt, from the dotfiles";
      description = ''
        First-login wallpaper and login screen background. Afterwards the
        desktop wallpaper is changed in iNiR (Ctrl+Alt+T).
      '';
    };

    iconTheme = lib.mkOption {
      type = lib.types.str;
      default = "WhiteSur-dark";
      example = "Papirus-Dark";
      description = "Icon theme for GTK and, on first login, iNiR. Both examples are installed.";
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    (fromDotfiles "modules/desktop/niri.nix")
    (fromDotfiles "modules/desktop/inir.nix")
    { programs.inir.package = lib.mkForce inirPackage; }
    (fromDotfiles "modules/desktop/niricapture.nix")
    (fromDotfiles "modules/services/gvfs.nix")

    {
      assertions = [{
        assertion = config.users.users ? ${cfg.user} && config.users.users.${cfg.user}.isNormalUser;
        message = "nixosInstaller.desktop.user is \"${cfg.user}\", which is not a normal user in users.users.";
      }];

      # iNiR asks for nine languages, eight of which only GitHub has. One
      # answer of 503 for one of them used to end the whole installation.
      nixpkgs.overlays = [
        (_: prev: {
          tesseract = prev.tesseract // {
            override = args: prev.tesseract.override (args // { enableLanguages = cfg.ocrLanguages; });
          };
        })
      ];

      hardware.graphics.enable = lib.mkDefault true;
      hardware.bluetooth.enable = lib.mkDefault true;

      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
        wireplumber.enable = true;
      };

      # Unlock the keyring with the login password.
      security.pam.services.sddm.enableGnomeKeyring = true;

      programs.firefox.enable = lib.mkDefault true;
      environment.sessionVariables = {
        NIXOS_OZONE_WL = "1";
        # Where `inir hub`, the shell and its first start look for panels and
        # widgets. Set it to https://inir.space/hub/index.json for the newest
        # ones, which may need a newer iNiR than this one.
        INIR_HUB_SOURCES = lib.mkDefault "${panels}/index.json";
      };
      # Commands its scripts call before they have the session's PATH.
      systemd.user.services.inir.path = with pkgs; [ diffutils libsecret ncurses ];
      systemd.user.services.inir.environment.INIR_HUB_SOURCES = config.environment.sessionVariables.INIR_HUB_SOURCES;

      environment.systemPackages = with pkgs; [
        pkgs.${cfg.terminal}
        nautilus
        file-roller
        gnome-text-editor
        gnome-disk-utility
        loupe
        papers
        ffmpegthumbnailer
        libsecret
        papirus-icon-theme
        whitesur-icon-theme
        bibata-cursors
        desktop-file-utils
        sound-theme-freedesktop
      ];
      environment.pathsToLink = [ "/share/applications" "/share/icons" ];

      fonts.packages = with pkgs; [ noto-fonts noto-fonts-cjk-sans noto-fonts-color-emoji nerd-fonts.jetbrains-mono ];

      xdg.mime.defaultApplications =
        lib.genAttrs [ "text/html" "x-scheme-handler/http" "x-scheme-handler/https" ] (_: "firefox.desktop")
        // lib.genAttrs [ "image/png" "image/jpeg" "image/gif" "image/webp" "image/svg+xml" ] (_: "org.gnome.Loupe.desktop")
        // lib.genAttrs [ "video/mp4" "video/x-matroska" "video/webm" "audio/mpeg" "audio/flac" ] (_: "mpv.desktop")
        // {
          "application/pdf" = "org.gnome.Papers.desktop";
          "inode/directory" = "org.gnome.Nautilus.desktop";
          "text/plain" = "org.gnome.TextEditor.desktop";
        };

      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        # A file you already had where Home Manager wants its own is moved
        # aside instead of failing the activation.
        backupFileExtension = lib.mkDefault "before-home-manager";
        users.${cfg.user} = import ../home { inherit inputs; desktop = cfg; inherit xkb; stateVersion = config.system.stateVersion; };
      };
    }
  ]);
}
