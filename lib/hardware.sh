# shellcheck shell=bash
# Vendor lists are space-separated words and split on purpose.
# shellcheck disable=SC2034,SC2086
# What machine is this? Read from sysfs, which NI_SYSFS replaces in tests.

SYSFS="${NI_SYSFS:-/sys}"

# GPUs, one per line: vendor device-id pci-address, e.g. "nvidia 2684 0000:01:00.0"
detect_gpus() {
  local d class vendor device
  for d in "$SYSFS"/bus/pci/devices/*; do
    [ -r "$d/class" ] || continue
    class="$(cat "$d/class")"
    [[ "$class" = 0x03* ]] || continue
    vendor="$(cat "$d/vendor")"
    device="$(cat "$d/device")"
    case "$vendor" in
      0x8086) vendor=intel ;;
      0x1002) vendor=amd ;;
      0x10de) vendor=nvidia ;;
      0x1af4 | 0x1234 | 0x1b36 | 0x15ad | 0x80ee | 0x1414 | 0x1013) vendor=virtual ;;
      *) vendor=other ;;
    esac
    echo "$vendor ${device#0x} ${d##*/}"
  done
}

# NVIDIA generations by PCI device ID.
#   open        Turing (RTX 20, GTX 16) and newer: open kernel module
#   legacy_580  Maxwell, Pascal, Volta (GTX 750 to 10xx): the last branch with them
#   nouveau     Kepler and older: no current driver does Wayland well on them
nvidia_support() {
  local id=$((16#$1))
  if ((id >= 0x1e00)); then
    echo open
  elif ((id >= 0x1340)); then
    echo legacy_580
  else
    echo nouveau
  fi
}

is_laptop() {
  local t
  t="$(cat "$SYSFS/class/dmi/id/chassis_type" 2>/dev/null || echo 0)"
  case "$t" in 8 | 9 | 10 | 11 | 14 | 30 | 31 | 32) return 0 ;; esac
  any_file "$SYSFS"/class/power_supply/BAT*
}

detect_virtualisation() {
  local v
  v="${NI_VIRT:-$(systemd-detect-virt --vm 2>/dev/null || true)}"
  case "$v" in
    kvm | qemu | bochs) echo qemu ;;
    oracle) echo virtualbox ;;
    vmware) echo vmware ;;
    microsoft) echo hyperv ;;
    *) echo none ;;
  esac
}

# niri does not draw on the CPU: a virtual machine needs a GPU with 3D. Feature
# bit 0 of a virtio GPU says so; elsewhere there is no telling from in here.
virtual_gpu_has_no_3d() {
  local dev
  for dev in "$SYSFS"/bus/virtio/devices/*/; do
    [ "$(cat "$dev/device" 2>/dev/null)" = 0x0010 ] || continue
    [[ "$(cat "$dev/features" 2>/dev/null)" == 1* ]] || return 0
  done
  return 1
}

pci_bus_id() { # 0000:01:00.0 -> PCI:1@0:0:0, in decimal as the driver wants it
  local a="$1"
  [[ "$a" =~ ^([0-9a-f]+):([0-9a-f]+):([0-9a-f]+)\.([0-9a-f]+)$ ]] || return 1
  printf 'PCI:%d@%d:%d:%d' "$((16#${BASH_REMATCH[2]}))" "$((16#${BASH_REMATCH[1]}))" "$((16#${BASH_REMATCH[3]}))" "$((16#${BASH_REMATCH[4]}))"
}

# Sets GPU_VENDORS (space separated), NVIDIA_BRANCH, NVIDIA_OPEN, PRIME_* and
# GPU_NOTE from GPU, which is "auto" or a comma-separated list of vendors.
resolve_graphics() {
  local vendor id addr nv_id='' nv_addr='' igpu_addr='' found='' v
  NVIDIA_BRANCH=stable NVIDIA_OPEN=true PRIME_NVIDIA='' PRIME_INTEGRATED='' GPU_NOTE=''
  VIRT="$(detect_virtualisation)"
  while read -r vendor id addr; do
    case "$vendor" in
      nvidia) [ -n "$nv_id" ] || {
        nv_id="$id"
        nv_addr="$addr"
      } ;;
      intel | amd) [ -n "$igpu_addr" ] || igpu_addr="$addr" ;;
      virtual) ;;
      *) continue ;;
    esac
    in_list "$vendor" $found || found+="${found:+ }$vendor"
  done < <(detect_gpus)

  if [ "$GPU" = auto ]; then
    GPU_VENDORS="$found"
    if in_list nvidia $found && [ "$(nvidia_support "$nv_id")" = nouveau ]; then
      GPU_VENDORS=''
      for v in $found; do [ "$v" = nvidia ] || GPU_VENDORS+="${GPU_VENDORS:+ }$v"; done
      GPU_NOTE="this NVIDIA card is too old for the current drivers; it will use nouveau"
    fi
    [ -n "$GPU_VENDORS" ] || GPU_NOTE="${GPU_NOTE:-no known GPU found; generic drivers will be used}"
  else
    GPU_VENDORS="${GPU//,/ }"
    for v in $GPU_VENDORS; do
      in_list "$v" $found || GPU_NOTE="you asked for $v, which was not detected in this machine"
    done
  fi

  if in_list nvidia $GPU_VENDORS; then
    if [ -n "$nv_id" ] && [ "$(nvidia_support "$nv_id")" = legacy_580 ]; then
      NVIDIA_BRANCH=legacy_580 NVIDIA_OPEN=false
    fi
    # Offloading is for laptops, where the panel hangs off the integrated GPU.
    # On a desktop the monitor is on the NVIDIA card, which should render.
    if is_laptop && [ -n "$nv_addr" ] && [ -n "$igpu_addr" ]; then
      PRIME_NVIDIA="$(pci_bus_id "$nv_addr")"
      PRIME_INTEGRATED="$(pci_bus_id "$igpu_addr")"
    fi
  fi
}

graphics_summary() {
  local s="${GPU_VENDORS:-generic}"
  s="${s// / + }"
  if in_list nvidia $GPU_VENDORS; then
    s+=" (NVIDIA $([ "$NVIDIA_OPEN" = true ] && echo 'current driver, open module' || echo '580 legacy driver'))"
  fi
  [ -z "$PRIME_NVIDIA" ] || s+=", hybrid: integrated by default"
  [ "$VIRT" = none ] || s+=", $VIRT guest"
  printf '%s' "$s"
}

# text_console: the virtual console this runs on, or nothing in a graphical
# terminal or over SSH. sudo runs commands on a terminal of its own, so `tty`
# does not tell; one of the parent processes is still on the console.
text_console() {
  local pid="${1:-$$}" stat fields
  while [ "$pid" -gt 1 ] && read -r stat <"${PROC:-/proc}/$pid/stat"; do
    read -ra fields <<<"${stat##*) }" # state, parent, group, session, terminal
    # Major number 4, minor 1 to 63: /dev/tty1 to /dev/tty63
    if ((fields[4] > 4 * 256 && fields[4] < 4 * 256 + 64)); then
      echo "/dev/tty$((fields[4] - 4 * 256))"
      return 0
    fi
    pid="${fields[1]}"
  done 2>/dev/null
  return 0
}

memory_mib() { awk '/^MemTotal:/ { m = $2 } END { print int(m / 1024) }' "${PROC:-/proc}/meminfo" 2>/dev/null || echo 0; }
