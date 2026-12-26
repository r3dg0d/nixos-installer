# Graphics detection, from fake PCI devices.
load helpers
setup() {
  setup_machine
  . "$REPO/lib/common.sh"
  . "$REPO/lib/hardware.sh"
  GPU=auto
}
pci() { # pci ADDRESS VENDOR DEVICE [CLASS]
  local d="$T/sys/bus/pci/devices/$1"
  mkdir -p "$d"
  echo "0x$2" >"$d/vendor"; echo "0x$3" >"$d/device"; echo "0x${4:-030000}" >"$d/class"
}
laptop() { mkdir -p "$T/sys/class/dmi/id"; echo 10 >"$T/sys/class/dmi/id/chassis_type"; }

@test "Intel" { pci 0000:00:02.0 8086 a780; resolve_graphics; [ "$GPU_VENDORS" = intel ]; }
@test "AMD" { pci 0000:03:00.0 1002 744c; resolve_graphics; [ "$GPU_VENDORS" = amd ]; }
@test "devices that are not displays are ignored" {
  pci 0000:01:00.1 10de 22ba 040300
  resolve_graphics
  [ -z "$GPU_VENDORS" ]
  [[ "$GPU_NOTE" == *"no known GPU"* ]]
}

@test "current NVIDIA cards get the open module" {
  for id in 2684 1e04 2204 2c02; do
    pci 0000:01:00.0 10de $id
    resolve_graphics
    [ "$GPU_VENDORS $NVIDIA_BRANCH $NVIDIA_OPEN" = "nvidia stable true" ]
  done
}

@test "Maxwell, Pascal and Volta get the 580 branch and the closed module" {
  for id in 1381 13c2 1b80 1c03 1d81; do
    pci 0000:01:00.0 10de $id
    resolve_graphics
    [ "$NVIDIA_BRANCH $NVIDIA_OPEN" = "legacy_580 false" ]
  done
}

@test "Kepler stays with nouveau, and says so" {
  pci 0000:01:00.0 10de 1180
  resolve_graphics
  [ -z "$GPU_VENDORS" ]
  [[ "$GPU_NOTE" == *nouveau* ]]
}

@test "a hybrid laptop offloads, with bus IDs in decimal" {
  laptop
  pci 0000:00:02.0 8086 a7a0
  pci 0000:c1:00.0 10de 28a0 030200
  resolve_graphics
  [ "$GPU_VENDORS" = "intel nvidia" ]
  [ "$PRIME_NVIDIA $PRIME_INTEGRATED" = "PCI:193@0:0:0 PCI:0@0:2:0" ]
}

@test "a desktop with an integrated GPU does not offload" {
  pci 0000:00:02.0 8086 a780
  pci 0000:01:00.0 10de 2684
  resolve_graphics
  [ "$GPU_VENDORS" = "intel nvidia" ]
  [ -z "$PRIME_NVIDIA" ]
}

@test "--gpu overrides detection" {
  pci 0000:01:00.0 10de 2684
  GPU=amd resolve_graphics
  [ "$GPU_VENDORS" = amd ]
  [[ "$GPU_NOTE" == *"not detected"* ]]
}

@test "virtual machines get their guest tools" {
  pci 0000:00:01.0 1af4 1050
  NI_VIRT=kvm resolve_graphics
  [ "$GPU_VENDORS $VIRT" = "virtual qemu" ]
}

@test "a virtual GPU without 3D is noticed" {
  dev="$SYSFS/bus/virtio/devices/virtio3"
  mkdir -p "$dev"
  echo 0x0010 >"$dev/device"
  echo 0100000000000000000000000000110010000000 >"$dev/features"
  virtual_gpu_has_no_3d
  echo 1100000000000000000000000000110010000000 >"$dev/features"
  ! virtual_gpu_has_no_3d
}

@test "other machines are not told about 3D" {
  ! virtual_gpu_has_no_3d
}

@test "the text console is found through sudo's own terminal" {
  PROC="$BATS_TEST_TMPDIR/proc"
  mkdir -p "$PROC"/{40,30,20,10}
  # A shell on pts/3 (major 136), below sudo and the login shell on tty2
  echo "40 (bash) S 30 40 40 34819 40 0" >"$PROC/40/stat"
  echo "30 (sudo (x) y) S 20 30 30 1026 30 0" >"$PROC/30/stat"
  [ "$(text_console 40)" = /dev/tty2 ]
  # A terminal window: nothing above it is on a console
  echo "30 (ghostty) S 10 30 30 0 -1 0" >"$PROC/30/stat"
  echo "10 (systemd) S 1 10 10 0 -1 0" >"$PROC/10/stat"
  [ -z "$(text_console 40)" ]
}
