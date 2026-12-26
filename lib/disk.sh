# shellcheck shell=bash
# shellcheck disable=SC2034 # used by the scripts that source this
# Choosing, checking, partitioning and mounting the target disk.

GIB=$((1024 * 1024 * 1024))
MNT="${NI_MNT:-/mnt}"
CRYPT_NAME=cryptroot

# What this run mounted or opened, newest last. Cleanup touches nothing else.
OUR_MOUNTS=()
OUR_CRYPT=''
OUR_SWAP=''

list_disks() { lsblk -dpnro NAME,TYPE 2>/dev/null | awk '$2 == "disk" || $2 == "loop" { print $1 }'; }

# lsblk only answers for block devices.
is_block() { lsblk -dno NAME "$1" >/dev/null 2>&1; }
disk_field() { lsblk -dnro "$2" "$1" 2>/dev/null | head -n1; }
disk_bytes() { lsblk -dnbro SIZE "$1" 2>/dev/null | head -n1; }
disk_model() {
  local m
  m="$(lsblk -dno MODEL "$1" 2>/dev/null | sed 's/[[:space:]]*$//')"
  printf '%s' "${m:-unnamed disk}"
}
human_size() { numfmt --to=iec-i --suffix=B --format=%.1f "$1" 2>/dev/null || echo "$1 bytes"; }

# Whole disks under the live system: what the ISO, its store and / come from.
live_disks() {
  local mp src
  for mp in /iso /nix/.ro-store /nix/store /; do
    src="$(findmnt -nro SOURCE --mountpoint "$mp" 2>/dev/null)" || continue
    src="${src%%\[*}" # btrfs subvolumes: /dev/sda2[/root]
    is_block "$src" || continue
    # -s walks down to the devices it is built on: partitions, dm, loop files.
    lsblk -snpro NAME,TYPE "$src" 2>/dev/null | awk '$2 == "disk" { print $1 }'
  done | sort -u
}

# disk_problem DEV MIN_BYTES: why DEV cannot be the target, or nothing.
disk_problem() {
  local dev="$1" min="$2" type size mounts holders
  is_block "$dev" || {
    echo "not a block device"
    return
  }
  type="$(disk_field "$dev" TYPE)"
  case "$type" in
    disk) ;;
    loop) [ -n "${NI_ALLOW_LOOP:-}" ] || {
      echo "a loop device, not a disk"
      return
    } ;;
    part)
      echo "a partition; choose the whole disk"
      return
      ;;
    *)
      echo "not a disk (${type:-unknown type})"
      return
      ;;
  esac
  case "${dev##*/}" in
    zram* | ram* | fd* | sr* | *boot[0-9] | *rpmb)
      echo "not usable as a system disk"
      return
      ;;
  esac
  if live_disks | grep -qxF "$dev"; then
    echo "this is what the live system runs from"
    return
  fi
  if lsblk -nro FSTYPE "$dev" 2>/dev/null | grep -qx iso9660; then
    echo "holds a bootable ISO image"
    return
  fi
  [ "$(disk_field "$dev" RO)" != 1 ] || {
    echo "read-only"
    return
  }
  size="$(disk_bytes "$dev")"
  [[ "$size" =~ ^[0-9]+$ ]] && [ "$size" -gt 0 ] || {
    echo "no medium"
    return
  }
  if [ "$size" -lt "$min" ]; then
    echo "too small: $(human_size "$size"), needs $(human_size "$min")"
    return
  fi
  mounts="$(lsblk -nro MOUNTPOINTS "$dev" 2>/dev/null | sed 's/\\x0a/ /g; /^[[:space:]]*$/d' | tr '\n' ' ')"
  if [ -n "${mounts// /}" ]; then
    echo "in use, mounted at: ${mounts% }"
    return
  fi
  holders="$(lsblk -nro NAME,TYPE "$dev" 2>/dev/null | awk '$2 != "disk" && $2 != "part" && $2 != "loop" { print $1 " (" $2 ")" }' | sort -u | tr '\n' ' ')"
  if [ -n "$holders" ]; then
    echo "in use by an active volume: ${holders% }"
    return
  fi
}

# Things on DEV worth a second look before wiping, one per line.
disk_contents_warning() {
  lsblk -nro FSTYPE "$1" 2>/dev/null | sort -u | while read -r fs; do
    case "$fs" in
      linux_raid_member) echo "It is a member of a RAID array. Wiping it degrades or destroys the array." ;;
      LVM2_member) echo "It holds an LVM physical volume. Volume groups on it will be lost." ;;
      zfs_member) echo "It belongs to a ZFS pool. Wiping it damages the pool." ;;
      crypto_LUKS) echo "It holds an encrypted volume." ;;
      ntfs | BitLocker) echo "It holds a Windows filesystem." ;;
      apfs | hfsplus) echo "It holds a macOS filesystem." ;;
    esac
  done
  if [ "$(disk_field "$1" RM)" = 1 ]; then echo "It is a removable device."; fi
}

# Identifies the physical disk behind a name. diskseq changes when a device is
# unplugged and another one takes its name.
disk_fingerprint() {
  local dev="$1" seq
  seq="$(cat "/sys/class/block/${dev##*/}/diskseq" 2>/dev/null || echo -)"
  printf '%s|%s|%s' "$(lsblk -dnbo MAJ:MIN,SIZE,SERIAL,WWN,MODEL "$dev" 2>/dev/null | tr -s ' ')" "$seq" \
    "$(lsblk -nbro NAME,SIZE,FSTYPE,UUID "$dev" 2>/dev/null | tr '\n' ';')"
}

# A name for DEV that stays the same when disks are added or reordered.
stable_disk_path() {
  local dev="$1" link best=''
  for link in /dev/disk/by-id/*; do
    [ -L "$link" ] && [ "$(readlink -f "$link")" = "$dev" ] || continue
    case "${link##*/}" in wwn-* | nvme-eui.* | nvme-nvme.*) [ -n "$best" ] || best="$link" ;; *)
      best="$link"
      break
      ;;
    esac
  done
  printf '%s' "${best:-$dev}"
}

show_disk() { # show_disk DEV
  local dev="$1" serial
  serial="$(disk_field "$dev" SERIAL)"
  say "    device    $dev"
  say "    model     $(disk_model "$dev")"
  say "    size      $(human_size "$(disk_bytes "$dev")")"
  say "    serial    ${serial:-not reported}    bus $(disk_field "$dev" TRAN)"
  say "    contents"
  lsblk -no NAME,SIZE,FSTYPE,LABEL "$dev" 2>/dev/null | sed 's/^/      /' >&2
}

pick_disk() { # pick_disk MIN_BYTES: sets DISK
  local min="$1" d why n=0 ans
  local -a usable=() rejected=()
  if [ -n "$DISK" ]; then
    [[ "$DISK" = /dev/* ]] || die "$DISK is not a device path" "Use the full path, for example /dev/nvme0n1."
    d="$(readlink -f -- "$DISK" 2>/dev/null || true)"
    [ -n "$d" ] || die "$DISK does not exist"
    why="$(disk_problem "$d" "$min")"
    [ -z "$why" ] || die "$DISK cannot be used: $why" "$(disk_hint "$why" "$d")"
    DISK="$d"
    return 0
  fi
  while read -r d; do
    [ -n "$d" ] || continue
    why="$(disk_problem "$d" "$min")"
    if [ -z "$why" ]; then usable+=("$d"); else
      case "$why" in *"loop device"* | *"system disk"* | "no medium") ;; *) rejected+=("$d  $why") ;; esac
    fi
  done < <(list_disks)
  [ "${#rejected[@]}" -eq 0 ] || {
    say "  Not available:"
    printf '       %s\n' "${rejected[@]}" >&2
  }
  [ "${#usable[@]}" -gt 0 ] || die "no usable disk found" "It needs at least $(human_size "$min") and must not be in use."
  say "  Disks you can install to. ${C_BOLD}Everything on the one you choose will be erased.${C_OFF}"
  for d in "${usable[@]}"; do
    n=$((n + 1))
    printf '    %s%d%s  %-14s %9s  %-28s %s\n' "$C_BOLD" "$n" "$C_OFF" "$d" "$(human_size "$(disk_bytes "$d")")" \
      "$(disk_model "$d")" "$(lsblk -nro FSTYPE,LABEL "$d" | sed '/^ *$/d' | tr '\n' ',' | sed 's/,$//')" >&2
  done
  # No default on purpose, not even with a single disk.
  while :; do
    read_line ans "Number of the disk to erase and use:"
    if [[ "$ans" =~ ^[0-9]{1,3}$ ]] && ((10#$ans >= 1 && 10#$ans <= n)); then
      DISK="${usable[10#$ans - 1]}"
      return 0
    fi
    if in_list "$ans" "${usable[@]}"; then
      DISK="$ans"
      return 0
    fi
    say "    Type a number from 1 to $n."
  done
}

disk_hint() {
  case "$1" in
    *mounted*) echo "Unmount it first (umount, swapoff) if you are sure it is the right one." ;;
    *"active volume"*) echo "Deactivate it first: vgchange -an, mdadm --stop, or cryptsetup close." ;;
    *"live system"*) echo "Choose the disk you want to install to, not the installation medium." ;;
    *"ISO image"*) echo "If it is not your installation medium, clear it first: wipefs -a $2" ;;
    *) echo "List your disks with: lsblk" ;;
  esac
}

part_path() { # part_path DISK NUMBER: names ending in a digit take a "p"
  case "$1" in *[0-9]) printf '%sp%s' "$1" "$2" ;; *) printf '%s%s' "$1" "$2" ;; esac
}

plan_partitions() {
  local n=1
  P_ESP='' P_BIOS='' P_BOOT='' P_SWAP=''
  if [ "$BOOT_MODE" = uefi ]; then
    P_ESP="$(part_path "$DISK" $n)"
    n=$((n + 1))
  else
    P_BIOS="$(part_path "$DISK" $n)"
    n=$((n + 1))
    P_BOOT="$(part_path "$DISK" $n)"
    n=$((n + 1))
  fi
  if [ "$SWAP_GB" -gt 0 ]; then
    P_SWAP="$(part_path "$DISK" $n)"
    n=$((n + 1))
  fi
  P_ROOT="$(part_path "$DISK" $n)"
  ROOT_DEV="$P_ROOT"
  [ "$LUKS" = no ] || ROOT_DEV="/dev/mapper/$CRYPT_NAME"
}

show_partition_plan() {
  local fs="$FS"
  [ "$FS" != btrfs ] || fs="btrfs, compressed, subvolumes @ @home @nix"
  [ "$LUKS" = no ] || fs="LUKS2 encryption, then $fs"
  [ -z "$P_ESP" ] || say "    $P_ESP   1 GiB   EFI system partition, /boot (systemd-boot)"
  [ -z "$P_BIOS" ] || say "    $P_BIOS   1 MiB   BIOS boot (GRUB)"
  [ -z "$P_BOOT" ] || say "    $P_BOOT   1 GiB   ext4, /boot"
  [ -z "$P_SWAP" ] || say "    $P_SWAP   $SWAP_GB GiB   swap$([ "$LUKS" = no ] || echo ', re-encrypted with a new key at every boot')"
  say "    $P_ROOT   the rest   $fs"
}

sfdisk_script() {
  echo 'label: gpt'
  if [ "$BOOT_MODE" = uefi ]; then
    echo 'size=1GiB, type=U, name=ESP'
  else
    echo 'size=1MiB, type=21686148-6449-6E6F-744E-656564454649, name=bios-boot'
    echo 'size=1GiB, type=L, name=boot'
  fi
  [ "$SWAP_GB" -eq 0 ] || echo "size=${SWAP_GB}GiB, type=S, name=swap"
  echo 'type=L, name=nixos'
}

wait_for_partitions() {
  local p i
  for p in "$P_ESP" "$P_BIOS" "$P_BOOT" "$P_SWAP" "$P_ROOT"; do
    [ -n "$p" ] || continue
    for i in {1..40}; do
      ! is_block "$p" || continue 2
      # A loaded or slow kernel can need another look at the table.
      [ $((i % 10)) -ne 0 ] || blockdev --rereadpt "$DISK" >>"$LOG_FILE" 2>&1 || true
      udevadm settle --timeout=5 >>"$LOG_FILE" 2>&1 || true
      sleep 0.25
    done
    die "the partition $p did not appear after partitioning $DISK"
  done
}

mount_ours() { # mount_ours FSTYPE OPTIONS DEVICE TARGET
  run "creating $4" mkdir -p "$4"
  run "mounting $3" mount -t "$1" -o "$2" "$3" "$4"
  [ "$DRY_RUN" = yes ] || OUR_MOUNTS+=("$4")
}

prepare_disk() {
  local why part
  if [ "$DRY_RUN" = no ]; then
    ! mountpoint -q "$MNT" || die "$MNT is already mounted" "Unmount it first: umount -R $MNT"
    [ ! -e "/dev/mapper/$CRYPT_NAME" ] || die "/dev/mapper/$CRYPT_NAME already exists" "Close it first: cryptsetup close $CRYPT_NAME"
    # Last look, right before the first write.
    why="$(disk_problem "$DISK" "$MIN_BYTES")"
    [ -z "$why" ] || die "$DISK can no longer be used: $why. Nothing was changed."
    [ "$(disk_fingerprint "$DISK")" = "$DISK_FINGERPRINT" ] \
      || die "$DISK changed since you confirmed it. Nothing was changed." "Start the installer again and check the disk."
    DISK_TOUCHED=yes
  fi

  info "Partitioning $DISK"
  while read -r part; do
    [ "$part" = "$DISK" ] || run "clearing old signatures on $part" wipefs -af "$part"
  done < <(lsblk -npro NAME "$DISK" 2>/dev/null | sort -ru)
  run "clearing old signatures on $DISK" wipefs -af "$DISK"
  if [ "$DRY_RUN" = yes ]; then
    would "sfdisk --wipe always --wipe-partitions always $DISK, with:"
    sfdisk_script | sed 's/^/               /' >&2
  else
    sfdisk_script | sfdisk --wipe always --wipe-partitions always "$DISK" >>"$LOG_FILE" 2>&1 \
      || fail_with_log "partitioning $DISK failed"
    udevadm settle --timeout=15 >>"$LOG_FILE" 2>&1 || true
    wait_for_partitions
  fi

  if [ "$LUKS" = yes ]; then
    info "Encrypting $P_ROOT"
    if [ "$DRY_RUN" = yes ]; then
      would "cryptsetup luksFormat --type luks2 $P_ROOT and open it as $CRYPT_NAME (passphrase on stdin)"
    else
      printf '%s' "$LUKS_PASSWORD" | cryptsetup luksFormat --type luks2 --batch-mode --key-file - "$P_ROOT" >>"$LOG_FILE" 2>&1 \
        || fail_with_log "encrypting $P_ROOT failed"
      printf '%s' "$LUKS_PASSWORD" | cryptsetup open --key-file - "$P_ROOT" "$CRYPT_NAME" >>"$LOG_FILE" 2>&1 \
        || fail_with_log "opening the encrypted $P_ROOT failed"
      OUR_CRYPT="$CRYPT_NAME"
    fi
  fi

  info "Creating filesystems"
  [ -z "$P_ESP" ] || run "formatting $P_ESP" mkfs.vfat -F 32 -n BOOT "$P_ESP"
  [ -z "$P_BOOT" ] || run "formatting $P_BOOT" mkfs.ext4 -q -F -L boot "$P_BOOT"
  if [ -n "$P_SWAP" ] && [ "$LUKS" = no ]; then run "formatting $P_SWAP" mkswap -L swap "$P_SWAP"; fi
  if [ "$FS" = ext4 ]; then
    run "formatting $ROOT_DEV" mkfs.ext4 -q -F -L nixos "$ROOT_DEV"
    mount_ours ext4 defaults "$ROOT_DEV" "$MNT"
  else
    local o=compress=zstd,noatime sub
    run "formatting $ROOT_DEV" mkfs.btrfs -q -f -L nixos "$ROOT_DEV"
    mount_ours btrfs "$o" "$ROOT_DEV" "$MNT"
    for sub in @ @home @nix; do run "creating subvolume $sub" btrfs subvolume create "$MNT/$sub"; done
    run "unmounting $MNT" umount "$MNT"
    OUR_MOUNTS=()
    mount_ours btrfs "subvol=@,$o" "$ROOT_DEV" "$MNT"
    mount_ours btrfs "subvol=@home,$o" "$ROOT_DEV" "$MNT/home"
    mount_ours btrfs "subvol=@nix,$o" "$ROOT_DEV" "$MNT/nix"
  fi
  if [ -n "$P_ESP" ]; then
    mount_ours vfat fmask=0077,dmask=0077 "$P_ESP" "$MNT/boot"
  else
    mount_ours ext4 defaults "$P_BOOT" "$MNT/boot"
  fi
}

# The live system has no swap and keeps its own files in memory. Compiling next
# to that froze a machine with 6 GiB. The file is on the new system's own
# (perhaps encrypted) filesystem, and gone when the installer ends.
add_temporary_swap() {
  local file="$MNT/.installer-swap"
  if {
    if [ "$FS" = btrfs ]; then
      btrfs filesystem mkswapfile --size 6g "$file"
    else
      install -m 0600 /dev/null "$file" && fallocate -l 6G "$file" && mkswap "$file"
    fi && swapon "$file"
  } >>"$LOG_FILE" 2>&1; then
    OUR_SWAP="$file"
    log "temporary swap in $file"
  else
    rm -f "$file"
    warn "no temporary swap could be added; with little memory this may take long"
  fi
}

remove_temporary_swap() {
  [ -n "$OUR_SWAP" ] || return 0
  swapoff "$OUR_SWAP" >>"$LOG_FILE" 2>&1 || {
    log "could not stop using $OUR_SWAP"
    return 1
  }
  rm -f "$OUR_SWAP"
  OUR_SWAP=''
}

# A program that is just ending can hold on to a mount for a moment.
unmount_patiently() {
  local i
  for i in 1 2 3 4 5; do
    if umount -R "$1" >>"$LOG_FILE" 2>&1; then return 0; fi
    sleep 1
  done
  return 1
}

# Undo our mounts and mapping, newest first. Safe to call more than once.
release_disk() {
  local i rc=0
  [ "$DRY_RUN" = no ] || return 0
  remove_temporary_swap || rc=1
  for ((i = ${#OUR_MOUNTS[@]} - 1; i >= 0; i--)); do
    # nixos-install can leave /dev, /proc and /sys inside, so go recursively.
    if mountpoint -q "${OUR_MOUNTS[i]}"; then
      unmount_patiently "${OUR_MOUNTS[i]}" || {
        log "could not unmount ${OUR_MOUNTS[i]}"
        rc=1
      }
    fi
  done
  OUR_MOUNTS=()
  if [ -n "$OUR_CRYPT" ] && [ -e "/dev/mapper/$OUR_CRYPT" ]; then
    cryptsetup close "$OUR_CRYPT" >>"$LOG_FILE" 2>&1 || {
      log "could not close $OUR_CRYPT"
      rc=1
    }
  fi
  OUR_CRYPT=''
  return "$rc"
}
