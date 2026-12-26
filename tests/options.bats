# Options, validation and the generated configuration.
load helpers
setup() { setup_machine; }

@test "unknown options and missing values are usage errors" {
  run "$REPO/install.sh" --frobnicate; assert_status 2
  run "$REPO/install.sh" --disk; assert_status 2; assert_output "--disk needs a value"
  assert_untouched
}

@test "passwords on the command line are refused with an alternative" {
  run "$REPO/install.sh" --password secret; assert_status 2; assert_output "--password-file"
  run "$REPO/install.sh" --luks-password secret; assert_status 2; assert_output "--luks-password-file"
}

@test "options of 0.1: --rice still works, --no-rice says what to use" {
  install_with --dry-run --rice; assert_status 0; assert_output "--profile desktop"
  run "$REPO/install.sh" --no-rice; assert_status 2; assert_output "--profile minimal"
}

@test "bad answers are refused" {
  for bad in "--hostname bad_host" "--hostname -x" "--user Root" "--user root" "--user 1abc" "--user nixbld1" \
    "--timezone Mars/Base" "--timezone ../../etc/passwd" "--locale en_US" "--locale xx_YY.UTF-8" "--keymap qq" \
    "--keymap-variant nope" "--swap -1" "--swap 1.5" "--fs zfs" "--profile huge" "--apps nothing" "--tools nothing" \
    "--gpu voodoo" "--terminal xterm"; do
    # shellcheck disable=SC2086
    install_with --dry-run $bad
    [ "$status" -ne 0 ] || { echo "accepted: $bad"; return 1; }
  done
  assert_untouched
}

@test "other names, places and keyboards end up in the configuration" {
  install_with --dry-run --user maria_2 --hostname wohnzimmer-pc --timezone Europe/Berlin --locale de_DE.UTF-8 \
    --keymap de --keymap-variant nodeadkeys
  assert_status 0
  assert_output 'networking.hostName = "wohnzimmer-pc";'
  assert_output 'users.users."maria_2" = {'
  assert_output 'time.timeZone = "Europe/Berlin";'
  assert_output 'i18n.defaultLocale = "de_DE.UTF-8";'
  assert_output 'services.xserver.xkb.variant = "nodeadkeys";'
  refute_output r3dg0d
}

@test "strings are escaped for Nix" {
  . "$REPO/lib/common.sh"
  [ "$(nix_str 'a"b\c${d}$e')" = '"a\"b\\c\${d}\$e"' ]
}

@test "the minimal profile has no desktop" {
  install_with --dry-run --profile minimal
  assert_status 0
  refute_output "nixosInstaller.desktop"
  refute_output "home.nix"
}

@test "a pipe is enough to start: the source is fetched as one revision" {
  tar -C "$REPO" --exclude=.git --transform 's,^\.,nixos-installer-x,' -czf "$T/src.tar.gz" .
  hook curl 'case "$*" in
    *"/commits/main"*) printf %040d 7 ;;
    *"/archive/"*) while [ "$1" != -o ]; do shift; done; cp "$T/src.tar.gz" "$2" ;;
  esac'
  run bash -c 'cat "$REPO/install.sh" | bash -s -- --defaults --dry-run --user sam --disk /dev/vda'
  assert_status 0
  assert_output "Dry run finished"
  # Everything came from the commit that "main" was at the start.
  calls "archive/$(printf %040d 7).tar.gz"
  assert_no_calls 'archive/main|/main/post-install.sh'
}

@test "NI_REF pins the revision, and a bad one is refused" {
  cp "$REPO/install.sh" "$T/install.sh"
  hook curl 'exit 22'
  NI_REF="$(printf %040d 9)" run bash "$T/install.sh" --dry-run
  assert_status 1
  assert_output "could not download"
  calls "archive/$(printf %040d 9)"
  assert_no_calls "/commits/"
  NI_REF='x;rm -rf /' run bash "$T/install.sh"
  assert_status 1
  assert_output "not a valid revision"
}

@test "prompts read the terminal while the script comes through a pipe" {
  answers 3
  run bash -c 'exec "$REPO/install.sh" --defaults --dry-run --user sam </dev/null'
  assert_status 0
  assert_output "device    /dev/vda"
}
