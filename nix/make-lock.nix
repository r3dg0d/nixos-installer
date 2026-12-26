# The flake.lock of an installed machine, made from this repository's own, so
# that a new system starts on exactly the revisions tested here.
#
#   nix eval --raw --file nix/make-lock.nix --argstr lockFile /path/flake.lock
#
# The machine's flake has nixpkgs, home-manager and installer as inputs; the
# installer's nixpkgs and home-manager follow the first two.
{ lockFile }:

let
  lock = builtins.fromJSON (builtins.readFile lockFile);
  own = lock.nodes.${lock.root}.inputs;
  # "follows" are paths from the root of the lock file, which moves one level up.
  nest = node: if !(node ? inputs) then node else node // {
    inputs = builtins.mapAttrs (_: to: if builtins.isList to then [ "installer" ] ++ to else to) node.inputs;
  };
  source = { type = "path"; path = "./vendor/nixos-installer"; };
in
assert lock.version == 7;
builtins.toJSON {
  version = 7;
  root = "root";
  nodes = builtins.mapAttrs (name: node: if name == own.nixpkgs || name == own.home-manager then node else nest node) (removeAttrs lock.nodes [ lock.root ]) // {
    root.inputs = {
      inherit (own) nixpkgs home-manager;
      installer = "installer";
    };
    installer = {
      inputs = own // {
        nixpkgs = [ "nixpkgs" ];
        home-manager = [ "home-manager" ];
      };
      locked = source;
      original = source;
      parent = [ ];
    };
  };
}
