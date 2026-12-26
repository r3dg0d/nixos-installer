{
  description = "NixOS installer and reusable desktop: niri + iNiR + NiriCapture, from r3dg0d's dotfiles";

  inputs = {
    # The stable release. Everything below follows it, so there is one nixpkgs.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # The desktop pieces are pinned by revision, not by branch: the dotfiles
    # carry a patch for exactly this iNiR, so they move together.
    dotfiles = {
      url = "github:r3dg0d/dotfiles/ffed7b83826da1ebe55f352239a1b02a3e52f31e";
      flake = false;
    };
    inir = {
      url = "github:snowarch/inir/121f0c7ace98f5a757a25f4923d9b9d734a6a7bc";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # iNiR's panels, at the last revision written against the iNiR above. Do not
    # trust their minInir alone: the next revision says 3.1.1 and needs 3.1.2.
    inir-hub = {
      url = "github:snowarch/inir-hub/299578ded6b04c5895f9a5ad6f4fa6752cc15520";
      flake = false;
    };
    niricapture = {
      url = "github:r3dg0d/NiriCapture/7db3cf1903ee3c6e1a7ade587e3c3a22bc145621";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs: import ./nix/outputs.nix inputs;
}
