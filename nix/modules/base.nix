# The base of every profile, minimal included.
{ lib, pkgs, ... }:

{
  networking.networkmanager.enable = lib.mkDefault true;
  hardware.enableRedistributableFirmware = lib.mkDefault true;
  services.fwupd.enable = lib.mkDefault true;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  # Old generations are what you roll back to, so keep a month of them.
  nix.gc = {
    automatic = lib.mkDefault true;
    dates = lib.mkDefault "weekly";
    options = lib.mkDefault "--delete-older-than 30d";
  };
  boot.loader.systemd-boot.configurationLimit = lib.mkDefault 10;
  boot.loader.grub.configurationLimit = lib.mkDefault 10;

  # Compressed swap in RAM: helps small machines and never touches the disk.
  zramSwap.enable = lib.mkDefault true;

  environment.systemPackages = (with pkgs; [
    git
    curl
    vim
    nano
    file
    unzip
    pciutils
    usbutils
    htop
  ]) ++ lib.attrValues (import ../tools.nix { inherit pkgs; src = ../..; });
}
