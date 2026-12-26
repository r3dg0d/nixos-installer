#!/usr/bin/env bash
# seed-desktop.sh SEED_DIR [--force niri|inir]
#
# Copies the first-login niri and iNiR settings into the user's home, writable,
# and only where there are none yet. Runs as the user, from Home Manager at
# every activation and from `desktop-reset`, which passes --force to move the
# current settings aside and start again.
set -euo pipefail

seed="$1"
force="${3:-}"
config="${XDG_CONFIG_HOME:-$HOME/.config}"

# Remember the seed in use, so desktop-reset can find it again.
state="${XDG_STATE_HOME:-$HOME/.local/state}/nixos-installer"
mkdir -p "$state"
ln -sfn "$seed" "$state/seed"

backup() {
  local dest
  dest="$1.backup-$(date +%Y%m%d-%H%M%S)"
  mv -- "$1" "$dest"
  echo "moved $1 to $dest"
}

# niri: config.kdl decides. niri writes its own default when it is missing.
if [ "$force" = niri ] && [ -e "$config/niri" ]; then backup "$config/niri"; fi
if [ ! -e "$config/niri/config.kdl" ]; then
  mkdir -p "$config/niri"
  cp -r --no-preserve=mode,ownership "$seed/niri/." "$config/niri/"
  echo "wrote the first-run niri configuration to $config/niri"
fi

# iNiR: settings may hold tokens for the services you connect, hence 0600.
if [ "$force" = inir ] && [ -e "$config/inir/config.json" ]; then backup "$config/inir/config.json"; fi
if [ ! -e "$config/inir/config.json" ] && [ ! -d "$config/illogical-impulse" ]; then
  mkdir -p "$config/inir"
  chmod 0700 "$config/inir"
  install -m 0600 "$seed/inir/config.json" "$config/inir/config.json"
  echo "wrote the first-run iNiR settings to $config/inir/config.json"
fi
