# Shared setup: a fake machine whose commands only write down their calls.
# shellcheck shell=bash

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

CHANGING=(sfdisk wipefs mkfs.vfat mkfs.ext4 mkfs.btrfs mkswap swapon swapoff cryptsetup btrfs mount umount blockdev fallocate
  partprobe udevadm nixos-install nixos-enter nixos-rebuild chpasswd loadkeys chown sync reboot systemctl)

setup_machine() {
  export T="$BATS_TEST_TMPDIR"
  export TMPDIR="$T/tmp" MOCK_CALLS="$T/calls" MOCK_HOOKS="$T/hooks" MOCK_DISKS="$T/disks.json"
  mkdir -p "$T/bin" "$TMPDIR" "$MOCK_HOOKS" "$T/mnt" "$T/sys/firmware/efi/efivars" "$T/zoneinfo/Europe"
  : >"$MOCK_CALLS"
  touch "$T/zoneinfo/UTC" "$T/zoneinfo/Europe/Berlin"
  local c
  for c in "${CHANGING[@]}" nixos-generate-config mountpoint findmnt blkid nix curl git mkpasswd id sleep uname; do
    ln -s "$REPO/tests/mocks/recorder" "$T/bin/$c"
  done
  ln -s "$REPO/tests/mocks/lsblk" "$T/bin/lsblk"
  export PATH="$T/bin:$PATH"

  echo 'NAME="NixOS"
ID=nixos
VARIANT_ID="installer"' >"$T/os-release"
  export NI_OS_RELEASE="$T/os-release" NI_SYSFS="$T/sys" NI_MNT="$T/mnt" NI_ZONEINFO="$T/zoneinfo" NI_VIRT=none
  export NI_TTY="$T/tty" NO_COLOR=1
  unset NI_DISK NI_USER NI_PROFILE NI_PASSWORD NI_PASSWORD_HASH NI_CONFIRM_WIPE GITHUB_TOKEN NIX_CONFIG

  hook id 'echo 0'
  hook uname 'echo x86_64'
  # /iso is on a USB stick; everything else is not a separate mount.
  hook findmnt 'case "$*" in *"--mountpoint /iso") echo /dev/sdz1 ;; *) exit 1 ;; esac'
  hook mountpoint 'grep -qxF -- "${@: -1}" "$T/mounted" 2>/dev/null || exit 1'
  hook mount 'echo "${@: -1}" >>"$T/mounted"'
  hook umount 'grep -vxF -- "${@: -1}" "$T/mounted" >"$T/m2"; mv "$T/m2" "$T/mounted"'
  hook blkid 'case "$*" in *PARTUUID*) echo part-uuid-1 ;; *) echo fs-uuid-1 ;; esac'
  hook mkpasswd 'cat >"$T/mkpasswd.stdin"; echo "\$y\$j9T\$salt\$HASHEDVALUE"'
  hook nixos-generate-config 'echo "{ fileSystems.\"/\".device = \"/dev/disk/by-uuid/fs-uuid-1\"; }"'
  hook nix 'echo "/nix/store/system.drv"; echo "https://example.invalid/part.tar.gz"'
  # A partition table brings its partitions into being.
  hook sfdisk 'cat >"$T/sfdisk.stdin"; python3 "$REPO/tests/mocks/partition.py" "${@: -1}" <"$T/sfdisk.stdin"'
  hook nixos-install '
    mkdir -p "$T/mnt/etc" "$T/mnt/nix/var/nix/profiles" "$T/mnt/boot/EFI/systemd" "$T/mnt/boot/loader/entries" "$T/mnt/boot/grub"
    ln -sfn system-1-link "$T/mnt/nix/var/nix/profiles/system"
    echo x >"$T/mnt/boot/EFI/systemd/systemd-bootx64.efi"; echo x >"$T/mnt/boot/grub/grub.cfg"
    touch "$T/mnt/boot/loader/entries/nixos-generation-1.conf"
    user="$(sed -n "s/.*users\.users\.\"\(.*\)\" = {/\1/p" "$T/mnt/etc/nixos/configuration.nix")"
    echo "$user:x:1000:100::/home/$user:/bin/sh" >"$T/mnt/etc/passwd"
    cp "$T/mnt/etc/nixos/apps.json" "$T/installed-apps-$(grep -c "^nixos-install" "$MOCK_CALLS").json"'
  hook nixos-enter 'case "$*" in *chpasswd*) IFS=: read -r u h; echo "$u:$h:1::::::" >"$T/mnt/etc/shadow" ;; esac'
  export REPO

  disks '[
    {"NAME": "sda", "TYPE": "disk", "SIZE": "500107862016", "MODEL": "Old Drive", "SERIAL": "SATA1", "TRAN": "sata"},
    {"NAME": "sda1", "TYPE": "part", "SIZE": "500106813440", "FSTYPE": "ntfs", "LABEL": "Windows", "on": ["sda"]},
    {"NAME": "nvme0n1", "TYPE": "disk", "SIZE": "1000204886016", "MODEL": "Fast Drive", "SERIAL": "NVME1", "TRAN": "nvme"},
    {"NAME": "vda", "TYPE": "disk", "SIZE": "64424509440", "SERIAL": "VIRT1"},
    {"NAME": "mmcblk0", "TYPE": "disk", "SIZE": "62537072640", "MODEL": "eMMC"},
    {"NAME": "mmcblk0boot0", "TYPE": "disk", "SIZE": "4194304", "RO": "1"},
    {"NAME": "sdb", "TYPE": "disk", "SIZE": "8589934592", "MODEL": "Small Stick", "RM": "1"},
    {"NAME": "sdr", "TYPE": "disk", "SIZE": "500107862016", "MODEL": "Locked", "RO": "1"},
    {"NAME": "sdm", "TYPE": "disk", "SIZE": "500107862016", "MODEL": "Mounted"},
    {"NAME": "sdm1", "TYPE": "part", "SIZE": "500106813440", "FSTYPE": "ext4", "MOUNTPOINTS": "/data", "on": ["sdm"]},
    {"NAME": "sdw", "TYPE": "disk", "SIZE": "500107862016", "MODEL": "Swapping"},
    {"NAME": "sdw1", "TYPE": "part", "SIZE": "8589934592", "FSTYPE": "swap", "MOUNTPOINTS": "[SWAP]", "on": ["sdw"]},
    {"NAME": "sdl", "TYPE": "disk", "SIZE": "500107862016", "MODEL": "Volumes", "FSTYPE": "LVM2_member"},
    {"NAME": "vg-root", "PATH": "/dev/mapper/vg-root", "TYPE": "lvm", "SIZE": "400107862016", "FSTYPE": "ext4", "on": ["sdl"]},
    {"NAME": "sdx", "TYPE": "disk", "SIZE": "500107862016", "MODEL": "Array", "FSTYPE": "linux_raid_member"},
    {"NAME": "sdz", "TYPE": "disk", "SIZE": "62537072640", "MODEL": "Installer Stick", "FSTYPE": "iso9660", "LABEL": "nixos-26.11", "RM": "1"},
    {"NAME": "sdz1", "TYPE": "part", "SIZE": "1771438080", "FSTYPE": "iso9660", "MOUNTPOINTS": "/iso", "on": ["sdz"]}
  ]'
}

disks() { printf '%s\n' "$1" >"$MOCK_DISKS"; }
hook() { printf '%s\n' "$2" >"$MOCK_HOOKS/$1"; }
answers() { printf '%s\n' "$@" >"$T/tty"; }

# A run that needs no answers. Later options win.
install_with() {
  run "$REPO/install.sh" --defaults --user sam --disk /dev/vda --confirm-wipe /dev/vda "$@"
}
password_file() { echo 'hunter2 "$x' >"$T/pw"; chmod 600 "$T/pw"; echo "$T/pw"; }

calls() { grep -E -- "$1" "$MOCK_CALLS"; }
assert_no_calls() {
  if calls "$1"; then echo "unexpected calls (above)"; return 1; fi
}
# Everything that would change a disk or the running system.
assert_untouched() {
  assert_no_calls '^(sfdisk|wipefs|mkfs|mkswap|swapon|swapoff|cryptsetup|btrfs|mount |umount|nixos-install|nixos-enter|nixos-rebuild|chpasswd|loadkeys|chown|blockdev|partprobe)'
}
assert_output() { [[ "$output" == *"$1"* ]] || { echo "missing: $1"; echo "$output"; return 1; }; }
refute_output() { [[ "$output" != *"$1"* ]] || { echo "should not appear: $1"; echo "$output"; return 1; }; }
assert_status() { [ "$status" -eq "$1" ] || { echo "status $status, expected $1"; echo "$output"; return 1; }; }
