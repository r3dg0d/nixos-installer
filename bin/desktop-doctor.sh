#!/usr/bin/env bash
# desktop-doctor: read-only checks of the niri + iNiR desktop, with what to do
# about each problem. Exit status 1 when something is wrong.
set -uo pipefail

problems=0
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' N=$'\e[0m'; else G='' R='' Y='' N=''; fi
ok() { printf '%s  ok  %s %s\n' "$G" "$N" "$1"; }
bad() {
  printf '%s fail %s %s\n        %s\n' "$R" "$N" "$1" "$2"
  problems=$((problems + 1))
}
note() { printf '%s note %s %s\n' "$Y" "$N" "$1"; }
have() { command -v "$1" >/dev/null 2>&1; }
user_active() { systemctl --user is-active --quiet "$1"; }

case "${1:-}" in
  -h | --help)
    echo "Usage: desktop-doctor   (run inside the desktop, without sudo)"
    exit 0
    ;;
esac
[ "$(id -u)" -ne 0 ] || {
  echo "Run this as yourself, without sudo." >&2
  exit 2
}

echo "Programs"
for c in niri inir niricapture niricapture-record grim wf-recorder slurp wl-copy; do
  if have "$c"; then ok "$c"; else bad "$c is missing" "sudo nixos-rebuild switch"; fi
done

echo "Configuration"
config="${XDG_CONFIG_HOME:-$HOME/.config}"
if [ ! -e "$config/niri/config.kdl" ]; then
  bad "no niri configuration" "desktop-reset niri"
elif out="$(niri validate -c "$config/niri/config.kdl" 2>&1)"; then
  ok "niri configuration is valid"
else
  bad "the niri configuration has an error" "$(tail -n 3 <<<"$out" | tr '\n' ' ')  Undo your last edit, or: desktop-reset niri"
fi
if jq -e . "$config/inir/config.json" >/dev/null 2>&1; then ok "iNiR settings are readable"; else bad "iNiR settings are missing or damaged" "desktop-reset inir"; fi
if [ -w "$config/inir/config.json" ]; then ok "iNiR settings are writable"; else bad "iNiR cannot save its settings" "ls -l $config/inir/config.json"; fi

echo "Session"
if [ -z "${NIRI_SOCKET:-}" ]; then
  note "not inside a niri session; the checks below need one"
else
  if user_active niri.service; then ok "niri runs as a systemd service"; else bad "niri was not started through niri-session" "log out and choose Niri on the login screen"; fi
  if user_active inir.service; then ok "iNiR is running"; else bad "iNiR is not running" "inir service restart; journalctl --user -u inir -n 50"; fi
  family="$(jq -r '.panelFamily // "ii"' "$config/inir/config.json" 2>/dev/null)"
  if [ -e "$config/quickshell/inir/modules/$family/" ]; then ok "iNiR's panels ($family) are installed"; else
    bad "iNiR's panels ($family) are missing, so the shell shows nothing" "inir hub install $family; inir service restart"
  fi
  broken="$(journalctl --user -b -u inir -o cat --no-pager 2>/dev/null | grep -cE 'non-existent property|: Type [A-Za-z]+ unavailable' || true)"
  if [ "${broken:-0}" -eq 0 ]; then ok "every panel loaded"; else
    bad "$broken panel errors: the panels do not fit this iNiR" "journalctl --user -b -u inir | grep -E 'non-existent|unavailable'"
  fi
  # The bus name has one owner, so a second shell would show up as another process.
  shells="$(pgrep -u "$(id -u)" -fc '(^|/)(qs|quickshell)( |$)' || true)"
  if [ "${shells:-0}" -gt 1 ]; then note "$shells Quickshell processes (iNiR windows such as Settings add their own)"; fi
  env_out="$(systemctl --user show-environment)"
  for v in WAYLAND_DISPLAY NIRI_SOCKET XDG_CURRENT_DESKTOP; do
    if grep -q "^$v=" <<<"$env_out"; then ok "$v reaches user services"; else bad "$v is not set for user services" "log out and in again"; fi
  done
  for u in pipewire.service wireplumber.service xdg-desktop-portal.service; do
    if user_active "$u"; then ok "$u"; else bad "$u is not running" "systemctl --user restart $u"; fi
  done
  if niricapture-record status >/dev/null 2>&1; then note "a screen recording is running (Mod+Alt+R stops it)"; fi
fi

echo "System"
for u in NetworkManager.service display-manager.service; do
  if systemctl is-active --quiet "$u"; then ok "$u"; else bad "$u is not running" "journalctl -b -u $u -n 50"; fi
done
failed="$(systemctl --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')"
failed+="$(systemctl --user --failed --no-legend --plain | awk '{print $1}' | tr '\n' ' ')"
if [ -z "${failed// /}" ]; then ok "no failed services"; else bad "failed services: $failed" "systemctl status <name>"; fi

echo
if [ "$problems" -eq 0 ]; then echo "Everything checked is fine."; else
  echo "$problems problem(s) found."
  exit 1
fi
