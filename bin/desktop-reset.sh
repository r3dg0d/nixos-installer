#!/usr/bin/env bash
# Put the niri or iNiR settings back to the ones this desktop came with.
# The current ones are moved aside, never deleted.
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: desktop-reset niri|inir

  niri   keybindings, layout, window rules and displays (~/.config/niri)
  inir   panels, theme, wallpaper and shell settings (~/.config/inir/config.json)

The current settings are kept next to the new ones as *.backup-<date>.
USAGE
}

case "${1:-}" in
  niri | inir) what="$1" ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as yourself, without sudo: it resets your own settings." >&2
  exit 1
fi

seed="${XDG_STATE_HOME:-$HOME/.local/state}/nixos-installer/seed"
if [ ! -d "$seed/$what" ]; then
  echo "The original settings are not there. Run: sudo nixos-rebuild switch" >&2
  exit 1
fi

seed="$(readlink -f "$seed")"
script="$seed/seed-desktop.sh"
bash "$script" "$seed" --force "$what"
if [ "$what" = inir ]; then
  echo "Restart the shell to load them: inir service restart"
fi
