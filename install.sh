#!/usr/bin/env bash
# nixos-installer: install NixOS with the niri + iNiR desktop from the live ISO.
#
#   curl -fsSL https://raw.githubusercontent.com/r3dg0d/nixos-installer/main/install.sh | sudo bash
#   curl -fsSL .../install.sh | sudo bash -s -- --dry-run
#
# This erases the disk you choose, after asking. MIT licensed.
#
# The script works from a complete copy of the repository. When it is run on its
# own (through curl, or as a single file) it first downloads one revision of
# the whole repository and continues with the install.sh in there, so that all
# parts always belong together. NI_REF=<commit, tag or branch> picks the revision.
set -Eeuo pipefail

VERSION=2.0.0
RELEASE=26.11
REPOSITORY="${NI_INSTALLER_REPO:-r3dg0d/nixos-installer}"

bootstrap() {
  local ref="${NI_REF:-main}" rev dir url
  fail() {
    printf 'ERROR: %s\nNothing was changed.\n' "$*" >&2
    exit 1
  }
  command -v curl >/dev/null || fail "curl is needed to download the installer"
  [[ "$ref" =~ ^[A-Za-z0-9._/-]+$ ]] || fail "NI_REF is not a valid revision: $ref"
  rev="$ref"
  if ! [[ "$ref" =~ ^[0-9a-f]{40}$ ]]; then
    # Settle on one commit now; a branch could move between two downloads.
    rev="$(curl -fsSL --retry 3 --max-time 30 -H 'Accept: application/vnd.github.sha' \
      "${NI_GITHUB_API:-https://api.github.com}/repos/$REPOSITORY/commits/$ref")" \
      || fail "could not look up \"$ref\" on GitHub. Check the network, or set NI_REF to a full commit ID."
    [[ "$rev" =~ ^[0-9a-f]{40}$ ]] || fail "GitHub did not return a commit for \"$ref\""
  fi
  dir="$(mktemp -d /tmp/nixos-installer.XXXXXX)"
  url="${NI_GITHUB_URL:-https://github.com}/$REPOSITORY/archive/$rev.tar.gz"
  printf 'Downloading nixos-installer %s\n' "${rev:0:12}" >&2
  curl -fsSL --retry 3 --max-time 120 "$url" -o "$dir/source.tar.gz" || fail "could not download $url"
  mkdir "$dir/source"
  tar -xzf "$dir/source.tar.gz" -C "$dir/source" --strip-components=1 --no-same-owner || fail "the download is damaged"
  [ -f "$dir/source/lib/common.sh" ] || fail "revision ${rev:0:12} is older than installer 2.0 and cannot be started this way"
  export NI_SOURCE_REVISION="$rev"
  # Prompts use the terminal; stdin is this script when it comes from a pipe.
  exec bash "$dir/source/install.sh" "$@" </dev/null
}

SOURCE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-/nonexistent/x}")" 2>/dev/null && pwd || true)"
if [ -z "$SOURCE_DIR" ] || [ ! -f "$SOURCE_DIR/lib/common.sh" ] || [ ! -f "$SOURCE_DIR/flake.lock" ]; then
  bootstrap "$@"
fi

# shellcheck source=lib/common.sh
. "$SOURCE_DIR/lib/common.sh"
# shellcheck source=lib/disk.sh
. "$SOURCE_DIR/lib/disk.sh"
# shellcheck source=lib/hardware.sh
. "$SOURCE_DIR/lib/hardware.sh"
# shellcheck source=lib/config.sh
. "$SOURCE_DIR/lib/config.sh"
# shellcheck source=lib/repos.sh
. "$SOURCE_DIR/lib/repos.sh"

# ---------- choices (options win over NI_* variables) ----------
DISK="${NI_DISK:-}"
HOST_NAME="${NI_HOSTNAME:-}"
USER_NAME="${NI_USER:-}"
PASSWORD="${NI_PASSWORD:-}"
PASSWORD_HASH="${NI_PASSWORD_HASH:-}"
TIMEZONE="${NI_TIMEZONE:-}"
LOCALE="${NI_LOCALE:-}"
KEYMAP="${NI_KEYMAP:-}"
KEY_VARIANT="${NI_KEYMAP_VARIANT:-}"
SWAP_GB="${NI_SWAP_GB:-}"
LUKS="${NI_LUKS:-}"
LUKS_PASSWORD="${NI_LUKS_PASSWORD:-}"
FS="${NI_FS:-}"
PROFILE="${NI_PROFILE:-}"
APPS="${NI_APPS:-}"
TOOLS="${NI_TOOLS:-}"
GPU="${NI_GPU:-auto}"
TERMINAL="${NI_TERMINAL:-ghostty}"
GH_USER="${NI_GITHUB_USER:-r3dg0d}"
REPOS="${NI_REPOS:-}"
CLONE_REPOS="${NI_CLONE_REPOS:-}"
OPTIONAL="${NI_OPTIONAL:-yes}"
CONFIRM_WIPE="${NI_CONFIRM_WIPE:-}"
# Out of the environment of everything started from here on.
unset NI_PASSWORD NI_PASSWORD_HASH NI_LUKS_PASSWORD
REVISION="${NI_SOURCE_REVISION:-$(cat "$SOURCE_DIR/REVISION" 2>/dev/null || git -C "$SOURCE_DIR" rev-parse HEAD 2>/dev/null || echo unknown)}"

usage() {
  cat <<USAGE
nixos-installer $VERSION: NixOS $RELEASE with the niri + iNiR desktop.

Usage: install.sh [options]      run as root from the NixOS live ISO

Anything you do not give as an option is asked, or taken from its default
with --defaults.

What to install
  --profile NAME          minimal      base system, no graphical desktop
                          desktop      niri, iNiR, NiriCapture and essentials (default)
                          workstation  desktop plus applications you choose
  --apps A,B              application groups: $(app_names)
                          or "none"
  --tools A,B             r3dg0d's own command-line tools and fonts, or "none"
                          (names: nixos-apps list, or data/personal-tools.json)
  --gpu auto|LIST         nvidia, amd, intel or a list such as intel,nvidia
  --terminal NAME         ghostty (default), alacritty or foot
  --no-post-install       leave out all optional applications

Disk (everything on it is erased)
  --disk DEV              for example /dev/nvme0n1
  --fs ext4|btrfs         default: ext4
  --luks | --no-luks      encrypt the system partition (default: no)
  --luks-password-file F  read the passphrase from the first line of F
  --swap GB               swap partition in GiB (default: 0; RAM is compressed instead)
  --confirm-wipe DEV      confirm erasing DEV without the question; has to equal --disk

You and the computer
  --user NAME             login name, may use sudo
  --password-file F       read the password from the first line of F
  --password-hash-file F  read a mkpasswd hash from the first line of F
  --hostname NAME         default: nixos
  --timezone TZ           for example Europe/Berlin (default: UTC)
  --locale L              for example de_DE.UTF-8 (default: en_US.UTF-8)
  --keymap LAYOUT         keyboard layout, for example us, gb or de (default: us)
  --keymap-variant V      for example dvorak or nodeadkeys

Source code
  --clone-repos           clone all public repositories of --github-user to ~/src
  --repos A,B             clone only these
  --no-repos              clone nothing (default)
  --github-user NAME      default: r3dg0d

Running
  --dry-run               show everything that would happen and change nothing
  --defaults              use defaults instead of asking; disk, user and password
                          are still needed
  --debug                 show commands as they run, and Nix error traces
  --version, -h, --help

Environment variables: NI_DISK NI_HOSTNAME NI_USER NI_PASSWORD NI_PASSWORD_HASH
NI_TIMEZONE NI_LOCALE NI_KEYMAP NI_KEYMAP_VARIANT NI_SWAP_GB NI_LUKS
NI_LUKS_PASSWORD NI_FS NI_PROFILE NI_APPS NI_TOOLS NI_GPU NI_TERMINAL
NI_GITHUB_USER NI_REPOS NI_CLONE_REPOS NI_CONFIRM_WIPE NI_BOOT_MODE NI_REF
USAGE
}

# Names in the data files: keys at the top level, indented by two spaces.
json_names() { sed -n 's/^  "\([^"]*\)":.*/\1/p' "$SOURCE_DIR/data/$1.json"; }
app_names() { json_names categories | paste -sd ' '; }
app_description() { sed -n "s/^  \"$1\": \"\\(.*\\)\",\\{0,1\\}\$/\\1/p" "$SOURCE_DIR/data/categories.json"; }

parse_args() {
  local opt
  while [ $# -gt 0 ]; do
    opt="$1"
    case "$opt" in
      --disk | --hostname | --user | --password-file | --password-hash-file | --timezone | --locale | --keymap | \
        --keymap-variant | --swap | --luks-password-file | --fs | --profile | --apps | --tools | --gpu | --terminal | \
        --github-user | --repos | --confirm-wipe)
        [ $# -ge 2 ] && [ -n "$2" ] || usage_error "$opt needs a value"
        ;;
    esac
    case "$opt" in
      --disk)
        DISK="$2"
        shift
        ;;
      --hostname)
        HOST_NAME="$2"
        shift
        ;;
      --user)
        USER_NAME="$2"
        shift
        ;;
      --password-file)
        read_secret_file PASSWORD "$2"
        shift
        ;;
      --password-hash-file)
        read_secret_file PASSWORD_HASH "$2"
        shift
        ;;
      --timezone)
        TIMEZONE="$2"
        shift
        ;;
      --locale)
        LOCALE="$2"
        shift
        ;;
      --keymap)
        KEYMAP="$2"
        shift
        ;;
      --keymap-variant)
        KEY_VARIANT="$2"
        shift
        ;;
      --swap)
        SWAP_GB="$2"
        shift
        ;;
      --luks) LUKS=yes ;;
      --no-luks) LUKS=no ;;
      --luks-password-file)
        read_secret_file LUKS_PASSWORD "$2"
        shift
        ;;
      --fs)
        FS="$2"
        shift
        ;;
      --profile)
        PROFILE="$2"
        shift
        ;;
      --apps)
        APPS="$2"
        shift
        ;;
      --tools)
        TOOLS="$2"
        shift
        ;;
      --gpu)
        GPU="$2"
        shift
        ;;
      --terminal)
        TERMINAL="$2"
        shift
        ;;
      --github-user)
        GH_USER="$2"
        shift
        ;;
      --repos)
        REPOS="$2"
        CLONE_REPOS=yes
        shift
        ;;
      --clone-repos) CLONE_REPOS=yes ;;
      --no-repos)
        CLONE_REPOS=no
        REPOS=''
        ;;
      --no-post-install) OPTIONAL=no ;;
      --confirm-wipe)
        CONFIRM_WIPE="$2"
        shift
        ;;
      --defaults) ASSUME_DEFAULTS=yes ;;
      --dry-run) DRY_RUN=yes ;;
      --debug) DEBUG=yes ;;
      --version)
        echo "nixos-installer $VERSION ($REVISION)"
        exit 0
        ;;
      -h | --help)
        usage
        exit 0
        ;;
      # Options of installer 0.1.
      --password | --luks-password)
        usage_error "$opt was removed: other programs and logs can see command lines. Use $opt-file, or let the installer ask."
        ;;
      --rice)
        PROFILE="${PROFILE:-desktop}"
        DEPRECATED+=("$opt is now --profile desktop, the default")
        ;;
      --no-rice) usage_error "$opt was removed with the old theme. Use --profile minimal for a system without a desktop." ;;
      --system-repos | --build-repos) DEPRECATED+=("$opt has no effect any more; choose applications with --tools") ;;
      --no-system-repos | --no-build-repos) ;;
      *) usage_error "unknown option: $opt" ;;
    esac
    shift
  done
}
DEPRECATED=()
usage_error() {
  say "$1"
  say "See: install.sh --help"
  exit 2
}

# ---------- validators: print what is wrong and return 1 ----------
valid_hostname() {
  [[ "$1" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] \
    || {
      echo "Use letters, digits and hyphens for the hostname, up to 63, not starting or ending with a hyphen."
      return 1
    }
}
valid_username() {
  [[ "$1" =~ ^[a-z_][a-z0-9_-]{0,30}$ ]] \
    || {
      echo "Use lower-case letters, digits, - and _ for the login name, starting with a letter."
      return 1
    }
  # Accounts NixOS creates itself.
  if in_list "$1" root nobody messagebus polkituser sshd sddm rtkit geoclue nscd avahi flatpak wivrn fwupd-refresh \
    greeter ydotool input video audio wheel users disk tty render kvm uucp lp cdrom tape dialout floppy adm nogroup \
    || [[ "$1" = systemd-* || "$1" = nixbld* ]]; then
    echo "\"$1\" is a name the system uses itself. Choose another one."
    return 1
  fi
}
valid_timezone() {
  local dir
  [[ "$1" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || {
    echo "\"$1\" is not a timezone. Examples: Europe/Berlin, America/New_York, UTC."
    return 1
  }
  for dir in "${NI_ZONEINFO:-/etc/zoneinfo}" /usr/share/zoneinfo; do
    [ -d "$dir" ] || continue
    [ -f "$dir/$1" ] || {
      echo "There is no timezone \"$1\". Examples: Europe/Berlin, America/New_York, UTC."
      return 1
    }
    return 0
  done
}
valid_locale() {
  local name="${1%.UTF-8}"
  if [ "$1" = "$name" ] || ! grep -qxF -- "$name" "$SOURCE_DIR/data/locales.txt"; then
    echo "\"$1\" is not a locale. It looks like en_US.UTF-8, de_DE.UTF-8 or pt_BR.UTF-8."
    return 1
  fi
}
valid_keymap() {
  grep -qxF -- "$1" "$SOURCE_DIR/data/xkb-layouts.txt" \
    || {
      echo "There is no keyboard layout \"$1\". Examples: us, gb, de, fr, es, br, jp."
      return 1
    }
}
valid_swap() {
  [[ "$1" =~ ^[0-9]{1,4}$ ]] || {
    echo "Swap is a whole number of GiB, 0 for none."
    return 1
  }
}
valid_list() { # valid_list WHAT "a,b" NAME...
  local what="$1" list="$2" i
  shift 2
  for i in ${list//,/ }; do in_list "$i" "$@" || {
    echo "There is no $what \"$i\". Available: $*"
    return 1
  }; done
}

# ---------- steps ----------
BOOT_MODE='' MIN_BYTES=0 DESKTOP=yes DISK_FINGERPRINT='' DISK_TOUCHED=no DIED=no STAGE=starting
STEP=0
step() {
  STEP=$((STEP + 1))
  STAGE="$*"
  section "$STEP. $*"
}

check_system() {
  local c mem problems=0
  step "Checking this system"
  problem() {
    if [ "$DRY_RUN" = yes ]; then warn "$1 (fine for a dry run)"; else
      say "  ${C_RED}problem${C_OFF}  $1"
      log "problem: $1"
      problems=$((problems + 1))
    fi
  }
  [ "$(uname -m)" = x86_64 ] || problem "this is a $(uname -m) machine; only x86_64 is supported"
  [ "$(id -u)" -eq 0 ] || problem "not running as root; start it with sudo"
  if ! grep -qs '^VARIANT_ID="\?installer' "${NI_OS_RELEASE:-/etc/os-release}" && [ ! -d /iso ]; then
    problem "this is not the NixOS live ISO"
  fi
  for c in lsblk findmnt sfdisk wipefs blkid blockdev udevadm mkfs.vfat mkfs.ext4 mkfs.btrfs mkswap cryptsetup \
    nixos-generate-config nixos-install nixos-enter mkpasswd curl nix; do
    command -v "$c" >/dev/null 2>&1 || problem "the command $c is missing"
  done

  if [ -n "${NI_BOOT_MODE:-}" ]; then
    in_list "$NI_BOOT_MODE" uefi bios || die "NI_BOOT_MODE is uefi or bios, not \"$NI_BOOT_MODE\""
    BOOT_MODE="$NI_BOOT_MODE"
  elif [ -d "$SYSFS/firmware/efi/efivars" ]; then BOOT_MODE=uefi; else BOOT_MODE=bios; fi
  ok "started in $([ "$BOOT_MODE" = uefi ] && echo UEFI || echo 'legacy BIOS') mode"

  mem="$(memory_mib)"
  if [ "$mem" -lt 3500 ]; then warn "only $mem MiB of memory; 4 GiB or more is recommended to install"; else ok "$((mem / 1024)) GiB of memory"; fi

  if curl -fsS --retry 2 --max-time 15 -o /dev/null "${NI_CACHE_URL:-https://cache.nixos.org}/nix-cache-info" 2>>"$LOG_FILE"; then
    ok "connected to the internet"
  else
    problem "cache.nixos.org cannot be reached. Connect first: \"nmtui\" sets up Wi-Fi"
  fi
  [ "$problems" -eq 0 ] || die "this system is not ready to install from. Nothing was changed."
}

ask_profile() {
  step "What to install"
  choose PROFILE "Profile:" desktop \
    "minimal|base system for servers and tinkering, no desktop" \
    "desktop|the niri + iNiR desktop with the essentials" \
    "workstation|the desktop plus applications you choose next"
  case "$PROFILE" in minimal)
    DESKTOP=no
    MIN_BYTES=$((12 * GIB))
    ;;
  *)
    DESKTOP=yes
    MIN_BYTES=$((40 * GIB))
    ;;
  esac
  in_list "$TERMINAL" ghostty alacritty foot || die "--terminal is ghostty, alacritty or foot"
  local v
  for v in ${GPU//,/ }; do
    in_list "$v" nvidia amd intel || [ "$GPU" = auto ] || die "--gpu is auto, or a list of nvidia, amd and intel"
  done

  if [ "$OPTIONAL" = no ]; then APPS='' TOOLS=''; fi
  local -a apps tools
  mapfile -t apps < <(json_names categories)
  mapfile -t tools < <(json_names personal-tools)
  if [ "$PROFILE" = workstation ] && [ "$OPTIONAL" = yes ] && [ -z "$APPS" ]; then
    local a
    say "  Application groups:"
    for a in "${apps[@]}"; do printf '    %-14s %s\n' "$a" "$(app_description "$a")" >&2; done
    check_apps() { [ "$1" = none ] || valid_list "application group" "$1" "${apps[@]}"; }
    ask APPS "Groups, separated by commas, or none" "development,creative,communication,productivity" check_apps
  fi
  [ "$APPS" != none ] || APPS=''
  [ "$TOOLS" != none ] || TOOLS=''
  local why
  why="$(valid_list "application group" "$APPS" "${apps[@]}")" || die "$why"
  why="$(valid_list tool "$TOOLS" "${tools[@]}")" || die "$why"
  if [ "$DESKTOP" = no ] && [ -n "$APPS" ]; then die "application groups need a desktop; use --profile workstation"; fi
  local size=$((MIN_BYTES / GIB)) i
  for i in ${APPS//,/ }; do size=$((size + 5)); done
  MIN_BYTES=$((size * GIB))
}

ask_disk() {
  step "Disk"
  pick_disk "$MIN_BYTES"
  choose FS "Filesystem:" ext4 \
    "ext4|simple and proven" \
    "btrfs|compression and snapshots"
  ask_yes_no LUKS "Encrypt it? You type a passphrase at every start" no
  if [ "$LUKS" = yes ] && [ "$DRY_RUN" = no ]; then
    [ -z "$LUKS_PASSWORD" ] || [ "${#LUKS_PASSWORD}" -ge 8 ] || die "the encryption passphrase needs at least 8 characters"
  fi
  ask SWAP_GB "Swap partition in GiB (0 is fine: memory is compressed instead)" 0 valid_swap
  SWAP_GB=$((10#$SWAP_GB))
  [ $((MIN_BYTES + SWAP_GB * GIB)) -le "$(disk_bytes "$DISK")" ] \
    || die "$DISK is too small for $SWAP_GB GiB of swap next to the system"
  plan_partitions
  GRUB_DEVICE="$(stable_disk_path "$DISK")"
}

ask_computer() {
  step "Keyboard, language and time"
  # Before any password, so that it is typed on the layout it will be used on.
  ask KEYMAP "Keyboard layout (us, gb, de, fr, ...)" us valid_keymap
  if [ -n "$KEY_VARIANT" ]; then
    grep -qxF -- "$KEYMAP $KEY_VARIANT" "$SOURCE_DIR/data/xkb-variants.txt" \
      || die "the layout $KEYMAP has no variant \"$KEY_VARIANT\""
  fi
  load_console_keymap
  ask LOCALE "Language and formats" en_US.UTF-8 valid_locale
  ask TIMEZONE "Timezone, such as Europe/Berlin" UTC valid_timezone
  ask HOST_NAME "Name for this computer" nixos valid_hostname
}

load_console_keymap() {
  local map console
  [ "$DRY_RUN" = no ] && [ "$KEYMAP$KEY_VARIANT" != us ] || return 0
  case "$KEYMAP" in gb) map=uk ;; br) map=br-abnt2 ;; latam) map=la-latin1 ;; jp) map=jp106 ;; *) map="$KEYMAP" ;; esac
  console="$(text_console)"
  if [ -n "$console" ] && [ -z "$KEY_VARIANT" ] && loadkeys -C "$console" "$map" >>"$LOG_FILE" 2>&1; then
    info "The keyboard is now $KEYMAP."
  else
    warn "this terminal keeps its keyboard layout, but you will log in with $KEYMAP${KEY_VARIANT:+ ($KEY_VARIANT)}. Choose a password you can type on both."
  fi
}

ask_user() {
  step "Your account"
  ask USER_NAME "Login name" "" valid_username
  if [ "$DRY_RUN" = yes ]; then
    info "A dry run needs no password."
    return 0
  fi
  if [ -n "$PASSWORD_HASH" ]; then
    [[ "$PASSWORD_HASH" =~ ^\$(y|gy|7|2b|6|5)\$[^:[:space:]]+$ ]] || die "the password hash is not one that mkpasswd makes"
    SECRETS+=("$PASSWORD_HASH")
  else
    ask_secret PASSWORD "Password for $USER_NAME" 1
    PASSWORD_HASH="$(printf '%s' "$PASSWORD" | mkpasswd -m yescrypt --stdin 2>>"$LOG_FILE")" || PASSWORD_HASH=''
    [[ "$PASSWORD_HASH" = \$y\$* ]] || die "mkpasswd could not hash the password"
    SECRETS+=("$PASSWORD_HASH")
  fi
  [ "$LUKS" = no ] || ask_secret LUKS_PASSWORD "Disk encryption passphrase" 8
}

show_summary() {
  local w
  step "Summary"
  say "    profile   $PROFILE$([ -z "$APPS" ] || echo " with ${APPS//,/, }")"
  [ -z "$TOOLS" ] || say "    tools     ${TOOLS//,/, }"
  if [ "$DESKTOP" = yes ]; then
    say "    desktop   niri, iNiR, NiriCapture, SDDM, $TERMINAL, Firefox"
    say "    graphics  $(graphics_summary)"
    [ -z "$GPU_NOTE" ] || warn "$GPU_NOTE"
    if virtual_gpu_has_no_3d; then
      warn "this virtual machine's GPU has no 3D acceleration, and niri cannot start without it: you would log in to a black screen. Turn it on first (in virt-manager: video Virtio with 3D acceleration, display Spice with OpenGL)"
    fi
  fi
  say "    computer  $HOST_NAME, NixOS $RELEASE"
  say "    user      $USER_NAME, may use sudo"
  say "    language  $LOCALE, keyboard $KEYMAP${KEY_VARIANT:+ ($KEY_VARIANT)}, timezone $TIMEZONE"
  [ "$CLONE_REPOS" != yes ] || say "    source    ${REPOS:-all public repositories} of $GH_USER in ~/src"
  say ""
  say "  ${C_BOLD}Disk${C_OFF}"
  show_disk "$DISK"
  while read -r w; do [ -z "$w" ] || warn "$w"; done < <(disk_contents_warning "$DISK")
  say ""
  say "  ${C_BOLD}New layout${C_OFF}, started by $([ "$BOOT_MODE" = uefi ] && echo systemd-boot || echo "GRUB on $GRUB_DEVICE")"
  show_partition_plan
}

prepare_config() {
  step "Preparing the configuration"
  STAGING="$WORK/nixos"
  # Not known before the disk is partitioned.
  ROOT_UUID=00000000-0000-0000-0000-000000000000
  SWAP_UUID="$ROOT_UUID" SWAP_PARTUUID="$ROOT_UUID"
  write_config "$STAGING"
  if command -v nix >/dev/null 2>&1; then
    info "Downloading the definitions and checking the whole system. This takes a few minutes."
    check_config "$STAGING"
    ok "the system evaluates and its sources can be reached"
  else
    warn "Nix is not available here, so the configuration was not evaluated"
  fi
}

confirm_wipe() {
  local typed=''
  say ""
  say "  ${C_RED}${C_BOLD}Everything on $DISK will be erased.${C_OFF}"
  say "  $(disk_model "$DISK"), $(human_size "$(disk_bytes "$DISK")"), serial $(disk_field "$DISK" SERIAL)"
  DISK_FINGERPRINT="$(disk_fingerprint "$DISK")"
  if [ -n "$CONFIRM_WIPE" ]; then
    [ "$(readlink -f -- "$CONFIRM_WIPE")" = "$DISK" ] || die "--confirm-wipe $CONFIRM_WIPE is not the chosen disk $DISK. Nothing was changed."
    info "Confirmed with --confirm-wipe."
    return 0
  fi
  read_line typed "Type $DISK to erase it, anything else to stop:"
  [ "$typed" = "$DISK" ] || die "not confirmed. Nothing was changed."
}

install_system() {
  local etc="$MNT/etc/nixos"
  step "Installing"
  prepare_disk
  if [ "$DRY_RUN" = yes ]; then
    would "nixos-generate-config --root $MNT, and the configuration shown below in $etc"
    would "nixos-install --root $MNT --flake $etc#$HOST_NAME --no-root-passwd"
    would "set the password of $USER_NAME (as a hash, on stdin)"
    return 0
  fi

  info "Describing this machine's hardware"
  ROOT_UUID="$(blkid -s UUID -o value "$P_ROOT")"
  [ -n "$ROOT_UUID" ] || die "$P_ROOT has no UUID"
  if [ -n "$P_SWAP" ]; then
    SWAP_UUID="$(blkid -s UUID -o value "$P_SWAP" || true)"
    SWAP_PARTUUID="$(blkid -s PARTUUID -o value "$P_SWAP")"
  fi
  write_config "$etc"
  nixos-generate-config --root "$MNT" --show-hardware-config >"$etc/hardware-configuration.nix" 2>>"$LOG_FILE" \
    || fail_with_log "detecting the hardware failed"
  write_lock "$etc"

  info "Installing. Most of it is downloaded; NiriCapture is compiled. This is the long part."
  [ "$DESKTOP" = no ] || [ "$(memory_mib)" -ge 12288 ] || add_temporary_swap
  run_nixos_install || fail_with_log "nixos-install failed"
  set_password
  verify_install
}

# Most of the system is thousands of downloads. Nix keeps what it has, so when
# a server had a bad moment, going on costs little and starting over a lot.
run_nixos_install() {
  local wait from
  for wait in ${NI_RETRY_WAITS:-10 30 60} end; do
    from="$(wc -c <"$LOG_FILE")"
    if nixos_install_once; then return 0; fi
    [ "$wait" != end ] && tail -c "+$((from + 1))" "$LOG_FILE" | download_failed || return 1
    warn "a download failed. Trying again in $wait seconds; what is already there is kept."
    sleep "$wait"
  done
}

nixos_install_once() {
  local -a args=(--root "$MNT" --flake "$MNT/etc/nixos#$HOST_NAME" --no-root-passwd --no-channel-copy)
  [ "$DEBUG" = no ] || args+=(--show-trace)
  local rc=0 cores
  # A compiler takes up to 2 GiB, and more of them than fit bring all to a halt.
  cores=$(($(memory_mib) / 2048))
  [ "$cores" -ge "$(nproc)" ] || args+=(--cores "$((cores > 0 ? cores : 1))")
  log "+ nixos-install ${args[*]}"
  # Nix draws its progress bar only on a terminal, so without one stay quiet
  # and show a line now and then.
  # In a process group of its own, so that stopping it also stops its children.
  setsid nixos-install "${args[@]}" >>"$LOG_FILE" 2>&1 </dev/null &
  INSTALL_PID=$!
  show_progress "$INSTALL_PID"
  wait "$INSTALL_PID" || rc=$?
  INSTALL_PID=''
  return "$rc"
}

show_progress() { # show_progress PID: elapsed time and size until PID ends
  local start=$SECONDS next=0 line used
  while kill -0 "$1" 2>/dev/null; do
    if [ $((SECONDS - start)) -ge "$next" ]; then
      used="$(df -B1 --output=used "$MNT/nix" 2>/dev/null | tail -n1 | tr -d ' ')"
      [ -z "$OUR_SWAP" ] || [ "${used:-0}" -lt $((6 * GIB)) ] || used=$((used - 6 * GIB))
      line="$(printf '%d:%02d min, %s installed' $(((SECONDS - start) / 60)) $(((SECONDS - start) % 60)) "$(human_size "${used:-0}")")"
      if [ -t 2 ]; then
        printf '\r    %s   ' "$line" >&2
        next=$((next + 2))
      else
        say "    $line"
        next=$((next + 60))
      fi
    fi
    sleep 1
  done
  [ ! -t 2 ] || printf '\n' >&2
}

set_password() {
  info "Setting the password"
  printf '%s:%s\n' "$USER_NAME" "$PASSWORD_HASH" | nixos-enter --root "$MNT" --silent -c 'chpasswd -e' >>"$LOG_FILE" 2>&1 \
    || fail_with_log "setting the password failed"
  # Without this the new system could not be used at all.
  awk -F: -v u="$USER_NAME" '$1 == u { print $2 }' "$MNT/etc/shadow" | grep -qxF -- "$PASSWORD_HASH" \
    || die "the password did not arrive in the new system"
}

verify_install() {
  local sys="$MNT/nix/var/nix/profiles/system" c bad=()
  info "Checking the result"
  [ -L "$sys" ] || bad+=("no system profile")
  if [ "$BOOT_MODE" = uefi ]; then
    [ -s "$MNT/boot/EFI/systemd/systemd-bootx64.efi" ] || bad+=("systemd-boot is not installed")
    any_file "$MNT"/boot/loader/entries/nixos-*.conf || bad+=("no boot entry")
  else
    [ -s "$MNT/boot/grub/grub.cfg" ] || bad+=("GRUB has no configuration")
  fi
  grep -q "^$USER_NAME:" "$MNT/etc/passwd" || bad+=("no account $USER_NAME")
  if [ "$DESKTOP" = yes ]; then
    for c in niri inir niricapture niricapture-record "$TERMINAL" firefox nautilus; do
      nixos-enter --root "$MNT" --silent -c "test -x /nix/var/nix/profiles/system/sw/bin/$c" >>"$LOG_FILE" 2>&1 || bad+=("$c is missing")
    done
  fi
  [ "${#bad[@]}" -eq 0 ] || die "the installed system is incomplete: $(printf '%s; ' "${bad[@]}")"
  ok "the system is installed and can start"
}

# Everything from here on may fail without harming the installed system.
install_optional() {
  local etc="$MNT/etc/nixos" list
  OPTIONAL_FAILED=()
  if [ "$OPTIONAL" = no ] || { [ -z "$APPS$TOOLS" ] && [ "$CLONE_REPOS" != yes ]; }; then return 0; fi
  step "Optional software"
  if [ "$DRY_RUN" = yes ]; then
    [ -z "$APPS$TOOLS" ] || would "add ${APPS:+applications $APPS }${TOOLS:+tools $TOOLS }in a second pass, keeping the system if that fails"
    [ "$CLONE_REPOS" != yes ] || would "clone ${REPOS:-all repositories} of $GH_USER to /home/$USER_NAME/src"
    return 0
  fi
  if [ -n "$APPS$TOOLS" ]; then
    cp "$etc/apps.json" "$WORK/apps.json"
    json_list() {
      list="${1//,/\", \"}"
      [ -z "$list" ] || printf '"%s"' "$list"
    }
    printf '{ "categories": [%s], "tools": [%s] }\n' "$(json_list "$APPS")" "$(json_list "$TOOLS")" >"$etc/apps.json"
    info "Installing ${APPS:+$APPS }$TOOLS"
    if run_nixos_install; then
      ok "optional applications installed"
    else
      cp "$WORK/apps.json" "$etc/apps.json"
      # The first pass is still complete; make it the one that starts.
      run_nixos_install || die "the boot menu could not be put back after an optional application failed"
      warn "the optional applications could not be installed; the system is fine without them"
      OPTIONAL_FAILED+=("applications: sudo nixos-apps add ${APPS//,/ } ${TOOLS//,/ }")
    fi
  fi
  if [ "$CLONE_REPOS" = yes ]; then
    # shellcheck disable=SC2086 # one word per repository
    clone_repos "$GH_USER" "$MNT/home/$USER_NAME/src" ${REPOS//,/ } || OPTIONAL_FAILED+=("some repositories: sudo nixos-apps clone")
    # By name, inside the new system, which knows the user's IDs.
    nixos-enter --root "$MNT" --silent -c "chown -R $USER_NAME: /home/$USER_NAME/src" >>"$LOG_FILE" 2>&1 \
      || warn "could not hand ~/src to $USER_NAME"
  fi
}

save_log() { # into the new system, readable by root only
  if [ "$DRY_RUN" = yes ] || [ "${#OUR_MOUNTS[@]}" -eq 0 ]; then return 0; fi
  mkdir -p "$MNT/var/log"
  install -m 0600 "$LOG_FILE" "$MNT/var/log/nixos-installer.log" || warn "the log could not be saved to the new system"
}

finish() {
  local f
  if [ "$DRY_RUN" = yes ]; then
    section "Dry run finished: nothing was changed"
    say "  The configuration it would write is in $STAGING:"
    say ""
    sed 's/^/    /' "$STAGING/configuration.nix" >&2
    return 0
  fi
  save_log
  sync
  release_disk || warn "the disk is still in use; it is released when you restart"
  STAGE=finished
  section "Finished"
  say "  NixOS is installed on $DISK."
  for f in "${OPTIONAL_FAILED[@]}"; do warn "Not installed. Later you can run: ${f#*: }  (${f%%: *})"; done
  say ""
  say "  1. Type ${C_BOLD}reboot${C_OFF} and remove the installation medium."
  [ "$LUKS" = no ] || say "  2. Type the encryption passphrase when it asks."
  if [ "$DESKTOP" = yes ]; then
    say "  $([ "$LUKS" = no ] && echo 2 || echo 3). Log in as $USER_NAME. The first login takes a moment longer."
    say ""
    say "  First steps:  Mod is the Windows key.  Mod+Space applications,  Mod+T terminal,"
    say "                Mod+/ all shortcuts,  Mod+Comma settings,  Print screenshot."
  else
    say "  $([ "$LUKS" = no ] && echo 2 || echo 3). Log in as $USER_NAME."
  fi
  say ""
  say "  Your configuration is in /etc/nixos. The log is /var/log/nixos-installer.log."
}

# ---------- leaving ----------
INSTALL_PID=''
on_error() { log "command failed (status $1) at line $2: $3"; }
# Ends a process group and waits for it: what still runs keeps /mnt busy.
stop_group() {
  local i
  kill -TERM -- "-$1" 2>/dev/null
  for ((i = 0; i < 100; i++)); do
    kill -0 -- "-$1" 2>/dev/null || return 0
    [ "$i" -ne 75 ] || kill -KILL -- "-$1" 2>/dev/null
    sleep 0.2
  done
}

on_exit() {
  local rc=$?
  trap - EXIT ERR INT TERM HUP
  set +e
  [ -z "$INSTALL_PID" ] || stop_group "$INSTALL_PID"
  if [ "$rc" -ne 0 ]; then
    [ "$DIED" = yes ] || {
      say ""
      say "  ${C_RED}${C_BOLD}Stopped${C_OFF} while $STAGE (status $rc)."
    }
    save_log
    if [ "$DISK_TOUCHED" = yes ]; then
      release_disk || say "  Some mounts are still active: umount -R $MNT"
      say "  $DISK has been changed and is not complete. You can start the installer again."
    else
      say "  No disk was changed."
    fi
    [ "$LOG_FILE" = /dev/null ] || say "  Log: $LOG_FILE"
  fi
  # A finished dry run leaves the generated preview for reading.
  if [ -n "${WORK:-}" ] && ! { [ "$DRY_RUN" = yes ] && [ "$rc" -eq 0 ]; }; then rm -rf "$WORK"; fi
  exit "$rc"
}

main() {
  parse_args "$@"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/nixos-installer-work.XXXXXX")"
  LOG_FILE="$(mktemp "${TMPDIR:-/tmp}/nixos-installer-log.XXXXXX")"
  trap on_exit EXIT
  trap 'on_error "$?" "$LINENO" "${BASH_COMMAND%% *}"' ERR
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  for secret in "$PASSWORD" "$PASSWORD_HASH" "$LUKS_PASSWORD"; do [ -z "$secret" ] || SECRETS+=("$secret"); done
  log "nixos-installer $VERSION ($REVISION)"

  say "${C_BOLD}NixOS installer $VERSION${C_OFF}   NixOS $RELEASE with the niri + iNiR desktop"
  [ "$DRY_RUN" = no ] || say "${C_GREEN}Dry run: this only shows what would happen.${C_OFF}"
  local d
  for d in "${DEPRECATED[@]}"; do warn "$d"; done

  check_system
  ask_profile
  ask_disk
  ask_computer
  ask_user
  resolve_graphics
  show_summary
  prepare_config
  [ "$DRY_RUN" = yes ] || confirm_wipe
  install_system
  install_optional
  finish
}

main "$@"
