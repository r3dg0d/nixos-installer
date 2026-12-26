#!/usr/bin/env bash
# nixos-update: update the pinned versions in /etc/nixos/flake.lock, build, and
# only then switch. If anything fails, the previous versions are put back.
set -euo pipefail

NIXOS_DIR="${NI_NIXOS_DIR:-/etc/nixos}"
REPO="${NI_INSTALLER_REPO:-r3dg0d/nixos-installer}"
BASE_URL="${NI_GITHUB_URL:-https://github.com}"
API_URL="${NI_GITHUB_API:-https://api.github.com}"
desktop=no ref=main switch=yes

usage() {
  cat <<'USAGE'
Usage: sudo nixos-update [options]

Updates NixOS and Home Manager within the release you installed, builds the
new system, shows what changes and switches to it.

  --desktop        also update the desktop: iNiR, NiriCapture and the dotfiles,
                   to the set tested together in the installer repository
  --ref REF        installer revision, tag or branch for --desktop (default: main)
  --build-only     update and build, do not switch
  -h, --help

Your own files (configuration.nix, home.nix, apps.json, flake.nix) are never
changed. To go back after a switch: sudo nixos-rebuild switch --rollback
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --desktop) desktop=yes ;;
    --ref)
      [ $# -ge 2 ] || {
        echo "--ref needs a value" >&2
        exit 2
      }
      ref="$2"
      shift
      ;;
    --build-only) switch=no ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "unknown option: $1 (see --help)" >&2
      exit 2
      ;;
  esac
  shift
done

die() {
  echo "ERROR: $*" >&2
  exit 1
}
[ "$(id -u)" -eq 0 ] || [ -n "${NI_TEST:-}" ] || die "run this with sudo"
[ -f "$NIXOS_DIR/flake.nix" ] && [ -f "$NIXOS_DIR/flake.lock" ] || die "$NIXOS_DIR has no flake.nix and flake.lock"

export NIX_CONFIG="experimental-features = nix-command flakes
${NIX_CONFIG:-}"

vendor="$NIXOS_DIR/vendor/nixos-installer"
work="$(mktemp -d)"
cp "$NIXOS_DIR/flake.lock" "$work/flake.lock"
committed=no vendor_swapped=no
finish() {
  local rc=$?
  trap - EXIT
  if [ "$committed" = no ]; then
    cp "$work/flake.lock" "$NIXOS_DIR/flake.lock"
    if [ "$vendor_swapped" = yes ]; then
      rm -rf "$vendor"
      mv "$vendor.previous" "$vendor"
    fi
    [ "$rc" -eq 0 ] || echo "Update failed; the previous versions are back in place. Your system was not changed." >&2
  fi
  rm -rf "$work"
  exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT TERM

if [ "$desktop" = yes ]; then
  [ -d "$vendor" ] || die "$vendor is missing; this system was not set up by the installer"
  [[ "$ref" =~ ^[A-Za-z0-9._/-]+$ ]] || die "bad revision: $ref"
  rev="$ref"
  if ! [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
    rev="$(curl -fsSL --retry 3 --max-time 30 -H 'Accept: application/vnd.github.sha' "$API_URL/repos/$REPO/commits/$ref")" \
      || die "could not look up $ref of $REPO on GitHub"
  fi
  [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || die "GitHub returned no revision for $ref"
  echo "==> fetching the desktop at ${rev:0:12}"
  curl -fsSL --retry 3 --max-time 120 "$BASE_URL/$REPO/archive/$rev.tar.gz" -o "$work/src.tar.gz" || die "download failed"
  mkdir "$work/src"
  tar -xzf "$work/src.tar.gz" -C "$work/src" --strip-components=1 --no-same-owner
  [ -f "$work/src/nix/outputs.nix" ] || die "$rev has no desktop modules"
  echo "$rev" >"$work/src/REVISION"
  rm -rf "$vendor.previous" "$vendor.new"
  cp -r "$work/src" "$vendor.new"
  mv "$vendor" "$vendor.previous"
  vendor_swapped=yes
  mv "$vendor.new" "$vendor"
fi

echo "==> updating flake.lock"
nix flake update --flake "path:$NIXOS_DIR"

host="${NI_HOST:-$(cat /proc/sys/kernel/hostname)}"
echo "==> building"
nix build "path:$NIXOS_DIR#nixosConfigurations.\"$host\".config.system.build.toplevel" -o "$work/system"

echo "==> changes"
nvd diff /run/current-system "$work/system" || true

if [ "$switch" = no ]; then
  committed=yes
  echo "Built, not switched. To use it: sudo nixos-rebuild switch"
  exit 0
fi
cp "$work/flake.lock" "$NIXOS_DIR/flake.lock.previous"
committed=yes
echo "==> switching"
nixos-rebuild switch --flake "path:$NIXOS_DIR#$host" \
  || die "the switch reported a problem (above). To go back: sudo nixos-rebuild switch --rollback"
echo "Done. A new kernel or driver is used after a reboot."
