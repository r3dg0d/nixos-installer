# nixos-apps, nixos-update, desktop-reset and cloning, on a fake /etc/nixos.
load helpers
setup() {
  setup_machine
  export NI_NIXOS_DIR="$T/etc" NI_SOURCE_DIR="$REPO" NI_LOCK="$T/lock" NI_HOST=box HOME="$T/home" NI_TEST=1
  mkdir -p "$T/etc/vendor/nixos-installer" "$HOME"
  echo '{ "categories": [], "tools": [] }' >"$T/etc/apps.json"
  echo '{}' >"$T/etc/flake.nix"
  echo old-lock >"$T/etc/flake.lock"
  echo mine >"$T/etc/configuration.nix"
  hook nix 'exit 0'
  apps="$REPO/post-install.sh"
}
teardown() { [ ! -d "$T/seed" ] || chmod -R u+w "$T/seed"; }
selection() { jq -c '[.categories, .tools]' "$T/etc/apps.json"; }

@test "adding records the choice as data and switches once" {
  run "$apps" add gaming dnscheck
  assert_status 0
  [ "$(selection)" = '[["gaming"],["dnscheck"]]' ]
  [ "$(grep -c '^nixos-rebuild switch' "$MOCK_CALLS")" -eq 1 ]
  [ "$(cat "$T/etc/configuration.nix")" = mine ]
}

@test "adding again changes nothing" {
  run "$apps" add gaming
  before="$(cat "$T/etc/apps.json")"
  : >"$MOCK_CALLS"
  run "$apps" add gaming
  assert_status 0
  assert_output "already installed"
  [ "$(cat "$T/etc/apps.json")" = "$before" ]
  assert_no_calls nixos-rebuild
}

@test "one that does not build is left out, the others are installed" {
  # Fails for any configuration that contains matrix.
  hook nix 'dir="$(grep -o "path:[^#]*" <<<"$*" | head -n1)"; ! grep -q matrix "${dir#path:}/apps.json"'
  hook nix "$(cat "$MOCK_HOOKS/nix") || { echo 'error: build of matrix failed' >&2; exit 1; }"
  run "$apps" add matrix dnscheck
  assert_status 1
  assert_output "error: build of matrix failed"
  assert_output "not installed: matrix"
  [ "$(selection)" = '[[],["dnscheck"]]' ]
  calls 'nixos-rebuild switch'
}

@test "removing" {
  echo '{ "categories": ["gaming", "creative"], "tools": [] }' >"$T/etc/apps.json"
  run "$apps" remove gaming
  assert_status 0
  [ "$(selection)" = '[["creative"],[]]' ]
}

@test "unknown names and damaged files are refused before anything happens" {
  run "$apps" add not-a-thing; assert_status 1; assert_output "nixos-apps list"
  echo '{ broken' >"$T/etc/apps.json"
  run "$apps" add gaming; assert_status 1; assert_output "not valid JSON"
  assert_untouched
}

@test "the list marks what is installed" {
  echo '{ "categories": [], "tools": ["matrix"] }' >"$T/etc/apps.json"
  run "$apps" list
  assert_output " * matrix"
  assert_output "   dnscheck"
}

page() { python3 -c 'import json,sys; n=int(sys.argv[1]); print(json.dumps([{"name": f"{sys.argv[2]}{i}", "fork": i==1, "private": False} for i in range(n)]))' "$1" "$2"; }

@test "cloning everything follows pages and skips forks" {
  page 100 a >"$T/p1"; page 3 b >"$T/p2"
  hook curl 'while [ "$1" != -o ]; do shift; done; out="$2"
    case "$*" in *"&page=1"*) cp "$T/p1" "$out" ;; *) cp "$T/p2" "$out" ;; esac; printf 200'
  hook id 'echo 1000'
  run "$apps" clone
  [ "$(grep -c '^git clone' "$MOCK_CALLS")" -eq 101 ]
  assert_no_calls 'r3dg0d/a1\.git'
}

@test "GitHub's request limit is explained" {
  hook curl 'printf 403'
  hook id 'echo 1000'
  run "$apps" clone
  assert_status 1
  assert_output "request limit"
}

@test "the GitHub token is not visible in the arguments of curl" {
  hook curl 'printf 403'
  hook id 'echo 1000'
  GITHUB_TOKEN=tok123 run "$apps" clone
  assert_no_calls tok123
}

@test "clone refuses names that leave the directory, and keeps going" {
  hook id 'echo 1000'
  run "$apps" clone ../evil good
  assert_status 1
  assert_output "could not clone: ../evil"
  calls 'git clone .*/good\.git'
}

@test "an update that does not build puts the old lock back" {
  hook nix 'case "$*" in "flake update"*) echo new-lock >"$T/etc/flake.lock" ;; "build"*) exit 1 ;; esac'
  run bash "$REPO/bin/nixos-update.sh"
  assert_status 1
  assert_output "previous versions are back"
  [ "$(cat "$T/etc/flake.lock")" = old-lock ]
  assert_no_calls nixos-rebuild
}

@test "a good update switches and keeps the previous lock" {
  hook nix 'case "$*" in "flake update"*) echo new-lock >"$T/etc/flake.lock" ;; esac'
  run bash "$REPO/bin/nixos-update.sh"
  assert_status 0
  [ "$(cat "$T/etc/flake.lock")" = new-lock ]
  [ "$(cat "$T/etc/flake.lock.previous")" = old-lock ]
  calls 'nixos-rebuild switch'
}

@test "a desktop update that does not build restores the modules" {
  echo original >"$T/etc/vendor/nixos-installer/marker"
  tar -C "$REPO" --exclude=.git --transform 's,^\.,x,' -czf "$T/src.tar.gz" .
  hook curl 'case "$*" in *"/commits/"*) printf %040d 7 ;; *) while [ "$1" != -o ]; do shift; done; cp "$T/src.tar.gz" "$2" ;; esac'
  hook nix 'case "$*" in "build"*) exit 1 ;; esac'
  run bash "$REPO/bin/nixos-update.sh" --desktop
  assert_status 1
  [ "$(cat "$T/etc/vendor/nixos-installer/marker")" = original ]
}

seed() {
  mkdir -p "$T/seed/niri/config.d" "$T/seed/inir"
  echo seeded >"$T/seed/niri/config.kdl"; echo '{"seeded":true}' >"$T/seed/inir/config.json"
  cp "$REPO/bin/seed-desktop.sh" "$T/seed/"
  chmod -R a-w "$T/seed/niri" "$T/seed/inir"
  bash "$T/seed/seed-desktop.sh" "$T/seed"
}

@test "first-run settings are writable, private, and never overwritten" {
  seed
  [ -w "$HOME/.config/niri/config.kdl" ] && [ -w "$HOME/.config/niri/config.d" ]
  [ "$(stat -c %a "$HOME/.config/inir/config.json")" = 600 ]
  echo edited >"$HOME/.config/niri/config.kdl"; echo edited >"$HOME/.config/inir/config.json"
  bash "$T/seed/seed-desktop.sh" "$T/seed"
  [ "$(cat "$HOME/.config/niri/config.kdl")" = edited ]
  [ "$(cat "$HOME/.config/inir/config.json")" = edited ]
}

@test "desktop-reset keeps a copy of what it replaces" {
  seed
  echo edited >"$HOME/.config/niri/config.kdl"
  hook id 'echo 1000'
  run bash "$REPO/bin/desktop-reset.sh" niri
  assert_status 0
  [ "$(cat "$HOME/.config/niri/config.kdl")" = seeded ]
  [ "$(cat "$HOME"/.config/niri.backup-*/config.kdl)" = edited ]
}
