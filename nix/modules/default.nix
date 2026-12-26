# Everything an installed machine can switch on through `nixosInstaller.*`.
# With nothing enabled this only sets the small base in ./base.nix.
{ inputs }:
{
  imports = [
    ./base.nix
    ./graphics.nix
    ./apps.nix
    (import ./desktop.nix { inherit inputs; })
  ];
}
