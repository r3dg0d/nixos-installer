# The niri configuration from the dotfiles with everything that belongs to one
# machine taken out. Every substitution fails the build when the dotfiles no
# longer contain what it replaces, and niri itself validates the result.
{ lib, runCommand, niri, dotfiles, terminal ? "ghostty", layout ? "us", variant ? "" }:

let
  # Values reach a KDL string, so quote them as JSON strings (same escapes).
  xkb = "layout ${builtins.toJSON layout}"
    + lib.optionalString (variant != "") "\n            variant ${builtins.toJSON variant}";
in
runCommand "niri-config"
{
  nativeBuildInputs = [ niri ];
  inherit xkb terminal;
} ''
  cp -r ${dotfiles}/home/niri $out
  chmod -R u+w $out
  cd $out/config.d

  substituteInPlace 10-input-and-cursor.kdl --replace-fail 'layout "us"' "$xkb"
  substituteInPlace 70-binds.kdl --replace-fail 'spawn "ghostty"' "spawn \"$terminal\""
  # With a PS/2 keyboard, as in many laptops, the kernel keeps Alt+Print for SysRq
  substituteInPlace 70-binds.kdl --replace-fail '    Alt+Print  { screenshot-window; }' \
    '    Alt+Print  { screenshot-window; }
    Shift+Print { screenshot-window; }'

  # Upstream this file holds the output block of one 3440x1440 monitor. Without
  # any output block niri picks each display's preferred mode and scale.
  cp ${./niri-user-extra.kdl} 90-user-extra.kdl

  if grep -rnE '^[[:space:]]*output[[:space:]]+"' $out; then
    echo "machine-specific output block left in the niri configuration" >&2
    exit 1
  fi
  if grep -rn '/home/' $out; then
    echo "absolute home path left in the niri configuration" >&2
    exit 1
  fi

  export HOME=$TMPDIR XDG_RUNTIME_DIR=$TMPDIR
  niri validate -c $out/config.kdl
''
