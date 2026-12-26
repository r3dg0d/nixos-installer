# Choosing a disk, and never the wrong one.
load helpers
setup() { setup_machine; }

refused() { # refused DISK REASON
  install_with --dry-run --disk "$1" --confirm-wipe "$1"
  assert_status 1
  assert_output "$2"
  assert_untouched
}

@test "partition names: SATA, VirtIO, NVMe, MMC" {
  . "$REPO/lib/common.sh"; . "$REPO/lib/disk.sh"
  [ "$(part_path /dev/sda 1)" = /dev/sda1 ]
  [ "$(part_path /dev/vda 3)" = /dev/vda3 ]
  [ "$(part_path /dev/nvme0n1 2)" = /dev/nvme0n1p2 ]
  [ "$(part_path /dev/mmcblk0 2)" = /dev/mmcblk0p2 ]
}

@test "each kind of disk is accepted" {
  for d in sda nvme0n1 vda mmcblk0; do
    install_with --dry-run --disk "/dev/$d"
    assert_status 0
    assert_output "device    /dev/$d"
  done
}

@test "the live medium is refused" { refused /dev/sdz "live system runs from"; }
@test "a partition is refused" { refused /dev/sda1 "a partition; choose the whole disk"; }
@test "a disk that does not exist is refused" { refused /dev/nope "not a block device"; }
@test "a path outside /dev is refused" { refused vda "not a device path"; }
@test "a disk that is too small is refused" { refused /dev/sdb "too small"; }
@test "a read-only disk is refused" { refused /dev/sdr "read-only"; }
@test "a mounted disk is refused" { refused /dev/sdm "mounted at: /data"; }
@test "a disk with active swap is refused" { refused /dev/sdw "[SWAP]"; }
@test "a disk under an active LVM volume is refused" { refused /dev/sdl "active volume: vg-root (lvm)"; }
@test "eMMC boot areas are refused" { refused /dev/mmcblk0boot0 "not usable as a system disk"; }

@test "the live medium is found through a device-mapper layer (Ventoy)" {
  disks '[{"NAME": "sdz", "TYPE": "disk", "SIZE": "62537072640"},
          {"NAME": "sdz1", "TYPE": "part", "SIZE": "1", "on": ["sdz"]},
          {"NAME": "ventoy", "PATH": "/dev/mapper/ventoy", "TYPE": "dm", "SIZE": "1", "on": ["sdz1"]}]'
  hook findmnt 'case "$*" in *"--mountpoint /iso") echo /dev/mapper/ventoy ;; *) exit 1 ;; esac'
  refused /dev/sdz "live system runs from"
}

@test "membership of a RAID array is pointed out" {
  install_with --dry-run --disk /dev/sdx
  assert_status 0
  assert_output "member of a RAID array"
}

@test "no disk is chosen by itself, not even with --defaults" {
  run "$REPO/install.sh" --defaults --dry-run --user sam
  assert_status 1
  assert_output "no terminal"
}

@test "with one usable disk the question is still asked" {
  disks '[{"NAME": "vda", "TYPE": "disk", "SIZE": "64424509440"}]'
  answers '' 1
  run "$REPO/install.sh" --defaults --dry-run --user sam
  assert_status 0
  assert_output "Type a number from 1 to 1."
}

@test "the list only offers usable disks and says why others are not" {
  answers 2
  run "$REPO/install.sh" --defaults --dry-run --user sam
  assert_status 0
  assert_output "/dev/sdz  this is what the live system runs from"
  assert_output "device    /dev/nvme0n1"
}

@test "erasing needs the exact name typed" {
  answers yes
  run "$REPO/install.sh" --defaults --user sam --password-file "$(password_file)" --disk /dev/vda
  assert_status 1
  assert_output "not confirmed. Nothing was changed."
  assert_untouched
}

@test "--confirm-wipe for another disk stops the installation" {
  install_with --password-file "$(password_file)" --confirm-wipe /dev/sda
  assert_status 1
  assert_untouched
}

@test "a disk that changed after confirmation is not erased" {
  # The name now belongs to another device by the time the disk is prepared.
  hook mountpoint 'sed -i s/VIRT1/OTHER9/ "$MOCK_DISKS"; exit 1'
  install_with --password-file "$(password_file)"
  assert_status 1
  assert_output "changed since you confirmed it. Nothing was changed."
  assert_no_calls '^(sfdisk|wipefs|mkfs)'
}

@test "swap that does not fit is refused" {
  install_with --dry-run --swap 40
  assert_status 1
  assert_output "too small for 40 GiB of swap"
}
