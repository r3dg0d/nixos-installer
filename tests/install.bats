# Whole runs of install.sh on the fake machine.
load helpers
setup() { setup_machine; }

@test "a dry run changes nothing and shows the plan and the configuration" {
  install_with --disk /dev/nvme0n1 --dry-run --luks --swap 8 --fs btrfs --profile workstation --tools dnscheck --clone-repos
  assert_status 0
  assert_untouched
  assert_output "sfdisk --wipe always"
  assert_output "LUKS2 encryption, then btrfs"
  assert_output 'networking.hostName = "nixos";'
  [ -z "$(ls -A "$T/mnt")" ]
}

@test "a dry run works without root, off NixOS and without asking for a password" {
  hook id 'echo 1000'
  echo 'ID=debian' >"$T/os-release"
  rm "$T/bin/nixos-install"
  install_with --dry-run
  assert_status 0
  assert_output "fine for a dry run"
}

@test "a real run refuses the same conditions" {
  hook id 'echo 1000'
  install_with --password-file "$(password_file)"
  assert_status 1
  assert_output "not running as root"
  assert_untouched
}

@test "UEFI with ext4: layout, bootloader, password, clean-up" {
  install_with --password-file "$(password_file)" --swap 4
  assert_status 0
  assert_output "NixOS is installed on /dev/vda"
  [ "$(cat "$T/sfdisk.stdin")" = 'label: gpt
size=1GiB, type=U, name=ESP
size=4GiB, type=S, name=swap
type=L, name=nixos' ]
  grep -q 'systemd-boot.enable = true' "$T/mnt/etc/nixos/configuration.nix"
  grep -q '^sam:\$y\$' "$T/mnt/etc/shadow"
  [ ! -s "$T/mounted" ]
}

@test "BIOS: a BIOS boot partition, and GRUB on a stable device" {
  rm -r "$T/sys/firmware"
  install_with --password-file "$(password_file)" --disk /dev/nvme0n1 --confirm-wipe /dev/nvme0n1
  assert_status 0
  grep -q 'name=bios-boot' "$T/sfdisk.stdin"
  grep -q 'boot.loader.grub.device = "/dev/' "$T/mnt/etc/nixos/configuration.nix"
  calls 'mkfs.ext4 .*/dev/nvme0n1p2'
  calls 'mkfs.ext4 .*/dev/nvme0n1p3'
}

@test "Btrfs: subvolumes and options" {
  install_with --password-file "$(password_file)" --fs btrfs
  assert_status 0
  for s in @ @home @nix; do calls "btrfs subvolume create .*/$s\$"; done
  calls 'mount -t btrfs -o subvol=@nix,compress=zstd,noatime /dev/vda2'
}

@test "encryption: the passphrase only travels on stdin, swap gets a random key" {
  hook cryptsetup 'cat >>"$T/cryptsetup.stdin"'
  echo 'long passphrase' >"$T/luks"
  install_with --password-file "$(password_file)" --luks --luks-password-file "$T/luks" --swap 2
  assert_status 0
  [ "$(cat "$T/cryptsetup.stdin")" = 'long passphraselong passphrase' ]
  assert_no_calls 'long passphrase'
  assert_no_calls '^mkswap'
  grep -q 'by-partuuid/part-uuid-1"; randomEncryption.enable = true' "$T/mnt/etc/nixos/configuration.nix"
  grep -q 'luks.devices.cryptroot.device = "/dev/disk/by-uuid/fs-uuid-1"' "$T/mnt/etc/nixos/configuration.nix"
}

@test "the interactive path: hidden password typed twice, defaults with Enter" {
  #       profile disk fs luks swap kbd locale tz host user  pw  pw  confirm
  answers ''      3    '' ''   ''   ''  ''     '' ''   sam   s3c s3x s3c s3c /dev/vda
  run "$REPO/install.sh"
  assert_status 0
  assert_output "The two did not match"
  refute_output s3c
  [ "$(cat "$T/mkpasswd.stdin")" = s3c ]
}

@test "a failing step stops everything and undoes only our mounts" {
  echo /somewhere/else >"$T/mounted"
  MOCK_FAIL='nixos-install *' install_with --password-file "$(password_file)"
  assert_status 1
  assert_output "nixos-install failed"
  assert_output "is not complete"
  [ "$(cat "$T/mounted")" = /somewhere/else ]
  assert_no_calls '^swapoff'
  [ -s "$T/mnt/var/log/nixos-installer.log" ]
}

@test "partitioning that fails is not followed by formatting" {
  MOCK_FAIL='sfdisk *' install_with --password-file "$(password_file)"
  assert_status 1
  assert_no_calls '^mkfs'
}

@test "Ctrl+C during the installation cleans up" {
  # Like Nix below nixos-install, the child outlives a kill of its parent only.
  hook nixos-install 'python3 -c "import time; time.sleep(30)" & echo $! >"$T/child"; kill -INT "$(cat "$T/pid")"; wait'
  pw="$(password_file)"
  # Tests that run in parallel start with SIGINT ignored, which bash cannot undo.
  run bash -c 'echo $$ >"$T/pid"; exec python3 -c "import os, signal, sys; signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])" "$REPO/install.sh" --defaults --user sam --disk /dev/vda --confirm-wipe /dev/vda --password-file "$1"' _ "$pw"
  assert_status 130
  assert_output "Stopped"
  [ ! -s "$T/mounted" ]
  ! kill -0 "$(cat "$T/child")" 2>/dev/null
}

@test "no network stops before the disk is touched" {
  MOCK_FAIL='curl *' install_with --password-file "$(password_file)"
  assert_status 1
  assert_output "cache.nixos.org cannot be reached"
  assert_untouched
}

@test "a desktop part that cannot be downloaded stops before the disk is touched" {
  MOCK_FAIL='curl *example.invalid*' install_with --password-file "$(password_file)"
  assert_status 1
  assert_output "cannot be downloaded: https://example.invalid/part.tar.gz"
  assert_untouched
}

@test "a configuration that does not evaluate stops before the disk is touched" {
  MOCK_FAIL='nix *drvPath*' install_with --password-file "$(password_file)"
  assert_status 1
  assert_output "could not be evaluated"
  assert_untouched
}

@test "a missing desktop program is an error, not a smaller desktop" {
  MOCK_FAIL='nixos-enter *bin/inir' install_with --password-file "$(password_file)"
  assert_status 1
  assert_output "inir is missing"
}

@test "optional applications that fail leave a finished system without them" {
  hook nixos-install "$(cat "$MOCK_HOOKS/nixos-install")
    ! grep -q gaming \"\$T/mnt/etc/nixos/apps.json\" || exit 1"
  install_with --password-file "$(password_file)" --profile workstation --apps gaming
  assert_status 0
  assert_output "the system is fine without them"
  assert_output "sudo nixos-apps add gaming"
  ! grep -q gaming "$T/mnt/etc/nixos/apps.json"
  # The last pass put the working system back in the boot menu.
  [ "$(grep -c '^nixos-install' "$MOCK_CALLS")" -eq 3 ]
}

@test "a repository that cannot be cloned is reported, and ownership goes by name" {
  MOCK_FAIL='git clone *missing*' install_with --password-file "$(password_file)" --user maria --repos good,missing
  assert_status 0
  assert_output "could not clone: missing"
  calls 'nixos-enter .*chown -R maria: /home/maria/src'
}

@test "nothing is cloned unless asked for" {
  install_with --password-file "$(password_file)"
  assert_status 0
  assert_no_calls '^git clone'
}

@test "passwords and hashes stay out of the log, the output and /etc/nixos" {
  install_with --password-file "$(password_file)" --debug
  assert_status 0
  for secret in 'hunter2' 'HASHEDVALUE'; do
    refute_output "$secret"
    assert_no_calls "$secret"
    ! grep -r "$secret" "$T/mnt/etc/nixos" "$T/mnt/var/log" "$TMPDIR"
  done
  [ "$(stat -c %a "$T/mnt/var/log/nixos-installer.log")" = 600 ]
}

@test "a tool that prints the password has it redacted" {
  . "$REPO/lib/common.sh"
  LOG_FILE="$T/log" SECRETS=('p*ss[1]')
  log "value p*ss[1] here"
  grep -qF 'value [redacted] here' "$T/log"
}

@test "a system whose password did not arrive is reported as broken" {
  hook nixos-enter 'case "$*" in *chpasswd*) echo "sam:!:1::::::" >"$T/mnt/etc/shadow" ;; esac'
  install_with --password-file "$(password_file)"
  assert_status 1
  assert_output "the password did not arrive"
}

@test "account IDs are left to NixOS" {
  install_with --dry-run
  refute_output "uid ="
  assert_no_calls '1000:100'
}

@test "a failed download is tried again, and the installation goes on" {
  hook nixos-install "$(cat "$MOCK_HOOKS/nixos-install")
    [ \"\$(grep -c '^nixos-install' \"\$MOCK_CALLS\")\" -gt 2 ] || { echo 'curl: (22) The requested URL returned error: 503'; exit 1; }"
  NI_RETRY_WAITS="0 0 0" install_with --password-file "$(password_file)"
  assert_status 0
  assert_output "Trying again"
  [ "$(grep -c '^nixos-install' "$MOCK_CALLS")" -eq 3 ]
}

@test "retries end, and a build that fails is not repeated" {
  hook nixos-install 'echo "error: unable to download https://example.invalid"; exit 1'
  NI_RETRY_WAITS="0 0" install_with --password-file "$(password_file)"
  assert_status 1
  [ "$(grep -c '^nixos-install' "$MOCK_CALLS")" -eq 3 ]
  : >"$MOCK_CALLS"
  hook nixos-install 'echo "error: Cannot build x.drv"; echo "  > gcc: no such option"; echo "error: Cannot build y.drv"; echo "  Reason: 1 dependency failed."; exit 1'
  NI_RETRY_WAITS="0 0" install_with --password-file "$(password_file)"
  assert_status 1
  [ "$(grep -c '^nixos-install' "$MOCK_CALLS")" -eq 1 ]
  # The cause is shown, not what followed from it.
  assert_output "gcc: no such option"
  refute_output "1 dependency failed"
}

@test "a machine with little memory gets swap for the installation only" {
  PROC="$T/proc" && mkdir -p "$PROC" && export PROC
  echo "MemTotal:        6000000 kB" >"$PROC/meminfo"
  install_with --password-file "$(password_file)"
  assert_status 0
  local swap="$T/mnt/.installer-swap"
  grep -qxF "swapon $swap" "$MOCK_CALLS"
  grep -q '^nixos-install .*--cores [12]$' "$MOCK_CALLS"
  grep -qxF "swapoff $swap" "$MOCK_CALLS"
  [ ! -e "$swap" ]
  # Before unmounting, or that would fail.
  [ "$(grep -nxF "swapoff $swap" "$MOCK_CALLS" | cut -d: -f1)" -lt "$(grep -n '^umount' "$MOCK_CALLS" | tail -n1 | cut -d: -f1)" ]
  : >"$MOCK_CALLS"
  MOCK_FAIL='nixos-install *' install_with --password-file "$(password_file)" --fs btrfs
  assert_status 1
  grep -qxF "btrfs filesystem mkswapfile --size 6g $swap" "$MOCK_CALLS"
  grep -qxF "swapoff $swap" "$MOCK_CALLS"
}
