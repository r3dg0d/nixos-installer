# shellcheck shell=bash
# Writing /etc/nixos for the new machine.

nix_cmd() { nix --extra-experimental-features 'nix-command flakes' "$@"; }

# The generated files, in DIR:
#   flake.nix                   pinned inputs; rarely edited
#   flake.lock                  the revisions tested with this installer
#   configuration.nix           this machine: yours to edit
#   home.nix                    your user's settings (desktop profiles)
#   apps.json                   optional applications, managed by nixos-apps
#   hardware-configuration.nix  written by nixos-generate-config
#   vendor/nixos-installer      the modules, so rebuilding needs nothing else
write_config() { # write_config DIR
  local dir="$1"
  mkdir -p "$dir"
  write_flake >"$dir/flake.nix"
  write_configuration >"$dir/configuration.nix"
  [ "$DESKTOP" = no ] || write_home >"$dir/home.nix"
  echo '{ "categories": [], "tools": [] }' >"$dir/apps.json"
  copy_modules "$dir/vendor/nixos-installer"
}

write_lock() { # write_lock DIR
  nix_cmd eval --raw --impure --expr \
    "import $(nix_str "$SOURCE_DIR/nix/make-lock.nix") { lockFile = $(nix_str "$SOURCE_DIR/flake.lock"); }" \
    >"$1/flake.lock" 2>>"$LOG_FILE" \
    || fail_with_log "writing flake.lock failed"
}

copy_modules() {
  local dest="$1" item
  mkdir -p "$dest"
  for item in flake.nix flake.lock nix bin lib data tests install.sh post-install.sh README.md LICENSE; do
    [ ! -e "$SOURCE_DIR/$item" ] || cp -r --no-preserve=ownership "$SOURCE_DIR/$item" "$dest/"
  done
  echo "$REVISION" >"$dest/REVISION"
}

write_flake() {
  cat <<NIX
# Written by nixos-installer $VERSION. The versions in use are in flake.lock;
# \`sudo nixos-update\` moves them forward.
{
  description = "NixOS on $HOST_NAME";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-$RELEASE";
    home-manager = {
      url = "github:nix-community/home-manager/release-$RELEASE";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The desktop modules, kept next to this file.
    installer = {
      url = "path:./vendor/nixos-installer";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };
  };

  outputs = { installer, ... }@inputs: {
    nixosConfigurations.$(nix_str "$HOST_NAME") = installer.lib.mkSystem {
      specialArgs = { inherit inputs; };
      modules = [ ./configuration.nix ];
    };
  };
}
NIX
}

write_boot() {
  if [ "$BOOT_MODE" = uefi ]; then
    cat <<'NIX'
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
NIX
  else
    cat <<NIX
  boot.loader.grub.enable = true;
  boot.loader.grub.device = $(nix_str "$GRUB_DEVICE");
NIX
  fi
  if [ "$LUKS" = yes ]; then
    printf '  boot.initrd.luks.devices.%s.device = %s;\n' "$CRYPT_NAME" "$(nix_str "/dev/disk/by-uuid/$ROOT_UUID")"
    if [ -n "$P_SWAP" ]; then
      cat <<NIX
  # Encrypted with a new random key at every boot, so there is no hibernation.
  swapDevices = [{ device = $(nix_str "/dev/disk/by-partuuid/$SWAP_PARTUUID"); randomEncryption.enable = true; }];
NIX
    fi
  elif [ -n "$P_SWAP" ]; then
    printf '  swapDevices = [{ device = %s; }];\n' "$(nix_str "/dev/disk/by-uuid/$SWAP_UUID")"
  fi
  if [ "$FS" = btrfs ]; then
    cat <<'NIX'
  fileSystems."/".options = [ "compress=zstd" "noatime" ];
  fileSystems."/home".options = [ "compress=zstd" "noatime" ];
  fileSystems."/nix".options = [ "compress=zstd" "noatime" ];
  services.btrfs.autoScrub.enable = true;
NIX
  fi
}

write_graphics() {
  local v list=''
  for v in $GPU_VENDORS; do list+=" $(nix_str "$v")"; done
  echo "  nixosInstaller.graphics = {"
  echo "    vendors = [$list ];"
  [ "$VIRT" = none ] || echo "    virtualisation = $(nix_str "$VIRT");"
  # shellcheck disable=SC2086 # a list of words
  if in_list nvidia $GPU_VENDORS; then
    echo "    nvidia.branch = $(nix_str "$NVIDIA_BRANCH");"
    echo "    nvidia.open = $NVIDIA_OPEN;"
    if [ -n "$PRIME_NVIDIA" ]; then
      cat <<NIX
    # Programs run on the integrated GPU; \`nvidia-offload <program>\` uses the other.
    nvidia.prime = {
      enable = true;
      nvidiaBusId = $(nix_str "$PRIME_NVIDIA");
      integratedBusId = $(nix_str "$PRIME_INTEGRATED");
    };
NIX
    fi
  fi
  echo "  };"
}

write_configuration() {
  cat <<NIX
# This machine. Edit it, then run: sudo nixos-rebuild switch
# Options: https://search.nixos.org/options
{ lib, pkgs, ... }:

{
  imports = [ ./hardware-configuration.nix ];

  # ── Starting up and disks ──────────────────────────────────────────────────
$(write_boot)

  # ── This computer ──────────────────────────────────────────────────────────
  networking.hostName = $(nix_str "$HOST_NAME");
  time.timeZone = $(nix_str "$TIMEZONE");
  i18n.defaultLocale = $(nix_str "$LOCALE");
  services.xserver.xkb.layout = $(nix_str "$KEYMAP");
  services.xserver.xkb.variant = $(nix_str "$KEY_VARIANT");
  console.useXkbConfig = true; # the same layout on text consoles

  # ── You ────────────────────────────────────────────────────────────────────
  # The password is not in here. Change it with \`passwd\`.
  users.users.$(nix_str "$USER_NAME") = {
    isNormalUser = true;
    description = $(nix_str "$USER_NAME");
    extraGroups = [ "wheel" "networkmanager" "video" "audio" ];
  };
$(
    if [ "$DESKTOP" = yes ]; then
      cat <<DESK

  # ── Desktop ────────────────────────────────────────────────────────────────
  nixosInstaller.desktop = {
    enable = true;
    user = $(nix_str "$USER_NAME");
    terminal = $(nix_str "$TERMINAL");
  };
  home-manager.users.$(nix_str "$USER_NAME").imports = [ ./home.nix ];

$(write_graphics)
DESK
    elif [ "$VIRT" != none ]; then
      printf '\n  nixosInstaller.graphics.virtualisation = %s;\n' "$(nix_str "$VIRT")"
    fi
  )

  # ── Programs ───────────────────────────────────────────────────────────────
  # Find packages at https://search.nixos.org/packages
  environment.systemPackages = with pkgs; [
  ];
  # Groups of applications, chosen with \`sudo nixos-apps\`.
  nixosInstaller.apps = lib.importJSON ./apps.json;

  # Allow programs that are not free software, such as Steam or NVIDIA's driver.
  nixpkgs.config.allowUnfree = true;

  # The release this machine was installed with. It is not the version in use:
  # leave it alone, also when you upgrade.
  system.stateVersion = $(nix_str "$RELEASE");
}
NIX
}

write_home() {
  cat <<'NIX'
# Your user's settings, managed by Home Manager.
# Options: https://home-manager-options.extranix.com
#
# niri (~/.config/niri) and iNiR (its Settings, Mod+Comma) are not set here:
# their files are yours to change directly.
{ lib, pkgs, ... }:

{
  # Examples:
  # programs.ghostty.settings.font-size = 14;
  # programs.git = { enable = true; settings.user.name = "Your Name"; };
}
NIX
}

# Evaluate the whole system, and with it fetch every input, before the disk is
# touched. Uses stand-in filesystems for the ones that do not exist yet. Then
# check that the prebuilt iNiR parts, which the NixOS cache does not have, can
# be downloaded.
check_config() { # check_config DIR
  local dir="$1" out url
  cat >"$dir/hardware-configuration.nix" <<'NIX'
{ lib, ... }:
{
  nixpkgs.hostPlatform = "x86_64-linux";
  fileSystems = lib.genAttrs [ "/" "/home" "/nix" ] (_: { device = "/dev/null"; fsType = "btrfs"; })
    // { "/boot" = { device = "/dev/null"; fsType = "vfat"; }; };
}
NIX
  write_lock "$dir"
  # shellcheck disable=SC2016 # ${} belongs to Nix
  out="$(nix_cmd eval --raw --no-write-lock-file "path:$dir#nixosConfigurations.\"$HOST_NAME\".config" --apply '
    config: let
      inir = config.programs.inir;
      urls = drv: map (s: s.url) (builtins.filter (s: s ? url) (drv.srcs or [ drv.src ]));
      parts = if inir.enable then with inir.package.prebuilt; urls qs-rs ++ urls inir-accel ++ urls inir-cli else [ ];
    in builtins.concatStringsSep "\n" ([ config.system.build.toplevel.drvPath ] ++ parts)' 2>>"$LOG_FILE")" \
    || fail_with_log "the configuration for this machine could not be evaluated"
  log "evaluated: $out"
  rm "$dir/hardware-configuration.nix"
  while read -r url; do
    [[ "$url" = http* ]] || continue
    curl -fsSIL --retry 3 --max-time 30 -o /dev/null "$url" 2>>"$LOG_FILE" \
      || die "a file the desktop needs cannot be downloaded: $url" "Nothing was changed. Try again later."
  done <<<"$out"
}
