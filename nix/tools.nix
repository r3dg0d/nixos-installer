# Commands installed on every machine: nixos-update, nixos-apps, desktop-doctor
# and desktop-reset.
{ pkgs, src }:

let
  inherit (pkgs) lib;
  # Only what nixos-apps reads, so other changes do not rebuild it.
  files = lib.fileset.toSource {
    root = src;
    fileset = lib.fileset.unions [ (src + "/lib") (src + "/data") ];
  };
  script = name: { file ? "bin/${name}.sh", inputs ? [ ] }: pkgs.writeShellApplication {
    inherit name;
    runtimeInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused ] ++ inputs;
    # The sources are checked with shellcheck in CI, together with their tests.
    checkPhase = "";
    text = lib.optionalString (name == "nixos-apps") "export NI_SOURCE_DIR=${files}\n"
      + builtins.readFile (src + "/${file}");
  };
in
{
  nixos-update = script "nixos-update" { inputs = with pkgs; [ curl gnutar gzip jq nvd ]; };
  nixos-apps = script "nixos-apps" { file = "post-install.sh"; inputs = with pkgs; [ curl git jq util-linux ]; };
  desktop-doctor = script "desktop-doctor" { inputs = with pkgs; [ jq systemd procps gawk ]; };
  desktop-reset = script "desktop-reset" { };
}
