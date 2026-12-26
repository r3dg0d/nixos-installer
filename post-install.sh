#!/usr/bin/env bash
# nixos-apps (post-install.sh): optional software on a machine set up by
# nixos-installer. The selection is data, in /etc/nixos/apps.json; no Nix file
# is ever edited, and an application that does not build is left out.
set -euo pipefail

SOURCE_DIR="${NI_SOURCE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]:-/nonexistent/x}")" 2>/dev/null && pwd || true)}"
NIXOS_DIR="${NI_NIXOS_DIR:-/etc/nixos}"
if [ ! -f "$SOURCE_DIR/lib/common.sh" ]; then SOURCE_DIR="$NIXOS_DIR/vendor/nixos-installer"; fi
if [ ! -f "$SOURCE_DIR/lib/common.sh" ]; then
  echo "This works on a system installed with nixos-installer 2.0 or newer; $NIXOS_DIR is not one." >&2
  exit 1
fi
# shellcheck source=lib/common.sh
. "$SOURCE_DIR/lib/common.sh"
# shellcheck source=lib/repos.sh
. "$SOURCE_DIR/lib/repos.sh"

APPS_JSON="$NIXOS_DIR/apps.json"
CATEGORIES="$SOURCE_DIR/data/categories.json"
CATALOG="$SOURCE_DIR/data/personal-tools.json"
GH_USER="${NI_GITHUB_USER:-r3dg0d}"
WORK=''

usage() {
  cat <<'USAGE'
Usage: nixos-apps list
       sudo nixos-apps add NAME...
       sudo nixos-apps remove NAME...
       nixos-apps clone [--github-user USER] [--dest DIR] [REPOSITORY...]

  list     application groups and r3dg0d's own tools, and which are installed
  add      build each one, then switch to a system with those that built
  remove   take them out again
  clone    download source code to ~/src: the repositories you name, or all
           public ones of USER (default r3dg0d). Set GITHUB_TOKEN if GitHub's
           request limit gets in the way.

The selection is kept in /etc/nixos/apps.json. Any other package goes into
/etc/nixos/configuration.nix.
USAGE
}

selected() { [ -f "$APPS_JSON" ] && jq -r '(.categories // []) + (.tools // []) | .[]' "$APPS_JSON"; }

list() {
  local installed
  installed="$(selected || true)"
  row() { # row NAME DESCRIPTION
    local mark=' '
    ! grep -qxF -- "$1" <<<"$installed" || mark='*'
    printf ' %s %-16s %s\n' "$mark" "$1" "$2"
  }
  echo "Application groups"
  while IFS=$'\t' read -r name text; do row "$name" "$text"; done < <(jq -r 'to_entries[] | [.key, .value] | @tsv' "$CATEGORIES")
  echo
  echo "r3dg0d's tools and fonts"
  while IFS=$'\t' read -r name text; do row "$name" "$text"; done < <(jq -r 'to_entries[] | [.key, .value.description] | @tsv' "$CATALOG")
  echo
  echo "* installed"
}

kind_of() { # categories, tools, or nothing for an unknown name
  if jq -e --arg n "$1" 'has($n)' "$CATEGORIES" >/dev/null; then
    echo categories
  elif jq -e --arg n "$1" 'has($n)' "$CATALOG" >/dev/null; then echo tools; fi
}

build() { # build DIR LOG: the system described in DIR
  nix --extra-experimental-features 'nix-command flakes' build --no-link --no-write-lock-file \
    "path:$1#nixosConfigurations.\"$HOST\".config.system.build.toplevel" >"$2" 2>&1 </dev/null
}

change() { # change add|remove NAME...
  local action="$1" name kind try
  local -a done_=() failed=()
  shift
  [ $# -gt 0 ] || {
    usage >&2
    exit 2
  }
  [ "$(id -u)" -eq 0 ] || [ -n "${NI_TEST:-}" ] || die "run this with sudo"
  [ -f "$APPS_JSON" ] || die "$APPS_JSON does not exist; this system was not set up by the installer"
  jq -e 'type == "object"' "$APPS_JSON" >/dev/null 2>&1 || die "$APPS_JSON is not valid JSON"
  for name in "$@"; do
    [ -n "$(kind_of "$name")" ] || die "there is no \"$name\"" "See: nixos-apps list"
  done

  exec 9>"${NI_LOCK:-/run/lock/nixos-apps.lock}"
  flock -n 9 || die "nixos-apps is already running"
  HOST="${NI_HOST:-$(cat /proc/sys/kernel/hostname)}"
  WORK="$(mktemp -d)"
  trap 'rm -rf "$WORK"' EXIT
  LOG_FILE="$WORK/log"
  # Everything is tried on a copy, so /etc/nixos only ever sees a working set.
  cp -r "$NIXOS_DIR" "$WORK/nixos"

  for name in "$@"; do
    kind="$(kind_of "$name")"
    try="$WORK/nixos/apps.json"
    if [ "$action" = add ]; then
      if selected | grep -qxF -- "$name"; then
        info "$name is already installed"
        continue
      fi
      cp "$try" "$WORK/before.json"
      jq --arg k "$kind" --arg n "$name" '.[$k] = ((.[$k] // []) + [$n] | unique)' "$WORK/before.json" >"$try"
      info "Building $name"
      if build "$WORK/nixos" "$WORK/$name.log"; then
        done_+=("$name")
      else
        cp "$WORK/before.json" "$try"
        failed+=("$name")
        warn "$name could not be built and is left out:"
        tail -n 8 "$WORK/$name.log" | cut -c1-200 | sed 's/^/      /' >&2
      fi
    else
      if ! selected | grep -qxF -- "$name"; then
        info "$name is not installed"
        continue
      fi
      cp "$try" "$WORK/before.json"
      jq --arg k "$kind" --arg n "$name" '.[$k] -= [$n]' "$WORK/before.json" >"$try"
      done_+=("$name")
    fi
  done

  if [ "${#done_[@]}" -gt 0 ]; then
    if [ "$action" = remove ]; then
      build "$WORK/nixos" "$WORK/remove.log" || {
        tail -n 8 "$WORK/remove.log" >&2
        die "the system does not build without ${done_[*]}; nothing was changed"
      }
    fi
    install -m 0644 "$WORK/nixos/apps.json" "$APPS_JSON.new"
    mv "$APPS_JSON.new" "$APPS_JSON"
    info "Switching"
    nixos-rebuild switch --flake "path:$NIXOS_DIR#$HOST" >&2 \
      || die "the new system reported a problem while starting (above)" "To go back: sudo nixos-rebuild switch --rollback"
    ok "$action: ${done_[*]}"
  else
    info "Nothing to change."
  fi
  [ "${#failed[@]}" -eq 0 ] || die "not installed: ${failed[*]}"
}

clone() {
  local dest="$HOME/src"
  local -a names=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --github-user)
        [ $# -ge 2 ] || die "--github-user needs a value"
        GH_USER="$2"
        shift
        ;;
      --dest)
        [ $# -ge 2 ] || die "--dest needs a value"
        dest="$2"
        shift
        ;;
      -*) die "unknown option: $1" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  [ "$(id -u)" -ne 0 ] || die "run this without sudo, so that the files are yours"
  clone_repos "$GH_USER" "$dest" "${names[@]}"
}

case "${1:-}" in
  list) list ;;
  add | remove) change "$@" ;;
  clone)
    shift
    clone "$@"
    ;;
  -h | --help | help) usage ;;
  '')
    usage >&2
    exit 2
    ;;
  *)
    say "unknown command: $1"
    [[ "$1" != --* ]] || say "The options of post-install.sh 0.1 were replaced by commands."
    usage >&2
    exit 2
    ;;
esac
