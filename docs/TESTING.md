# Testing

Everything CI runs can be run here, with Nix and flakes enabled.

```bash
nix flake check -L
```

That needs a lot of memory, because it evaluates twelve systems at once. Parts of it:

```bash
nix build -L .#checks.x86_64-linux.lint        # bash -n, ShellCheck, shfmt, nixpkgs-fmt
nix build -L .#checks.x86_64-linux.scripts     # the regression tests
nix build -L .#checks.x86_64-linux.properties  # what has to hold for the example systems
nix build -L .#checks.x86_64-linux.eval-desktop-nvidia
```

While working, `nix develop` has the tools, and the tests run directly:

```bash
tests/lint.sh
bats tests/disk.bats
nix fmt
```

## Regression tests

`tests/*.bats` run the real scripts against a fake machine: `tests/mocks`
stands in for every command that would change something and writes down how it
was called. No test needs root or touches a disk.

| File | Covers |
|---|---|
| `disk.bats` | which disks are refused, partition tables, partition names, clean-up of only its own mounts |
| `install.bats` | whole runs: UEFI, BIOS, ext4, Btrfs, LUKS, dry run, failures at each stage, secrets |
| `options.bats` | options, validation, `curl … \| bash`, pinned revisions |
| `hardware.bats` | GPU detection, NVIDIA generations, hybrid laptops, virtual machines |
| `apps.bats` | `nixos-apps`, `nixos-update`, `desktop-reset`, cloning |

## Virtual machines

`tests/vm/vm.py` boots an official ISO in QEMU/KVM, serves this working tree the
way GitHub would, and installs from it with `curl … | bash`. It only ever
attaches image files it creates below `--work`.

```bash
nix develop
export OVMF_FV=$(nix build --print-out-paths --no-link nixpkgs#OVMF.fd)/FV
tests/vm/vm.py --work /tmp/ni-vm --name desk --iso nixos-minimal-26.11….iso
tests/vm/vm.py --work /tmp/ni-vm2 --name mini --iso nixos-minimal-26.11….iso \
  --firmware bios --bus sata --options "--profile minimal --fs btrfs"
```

The account is `sam`, its password `correct horse`. `--options` takes any option
of `install.sh`; `--before` and `--after` run commands in the live system.
`--cache` and `--cache-key` point the guest at a binary cache on the host
(`nix-serve`), which saves downloads.

To look at an installed system, start it from Python. The keyboard and the
picture work like a person's would, and nothing is added to the system:

```python
import sys; sys.path.insert(0, "tests/vm")
import vm
v = vm.VM("/tmp/ni-vm", "desk", gl=True)   # no ISO: boots the disk
v.wait_still(); v.type("correct horse", enter=True)
v.key("meta_l+t"); v.screenshot("terminal")
```

The desktop needs `gl=True`, and a host GPU that QEMU can use: niri does not
draw without 3D acceleration.

### Release checklist

The parts to go through by hand before a release, with the state at 2.0.0.
"Seen" means on the screen of a system installed by the installer in QEMU.

| | State at 2.0.0 |
|---|---|
| UEFI and BIOS; virtio, NVMe and SATA; ext4 and Btrfs; with and without LUKS and swap | installed and started from its own disk |
| All questions at the text console, with wrong answers | seen |
| German keyboard: password in the installer, login screen, desktop | seen |
| Without a local cache, 6 GiB of memory, everything from the internet | installed |
| Ctrl+C during the installation, a failed download, starting again on the same disk | seen |
| Login screen, wrong password, first login with bar, dock and wallpaper | seen |
| Terminal, launcher, files, settings, quick settings, shortcut list, notifications | seen |
| Region, screen and window screenshots; recording started and stopped by key | files checked |
| Lock and unlock; lock before suspend | seen |
| `nixos-rebuild switch`, `--rollback`, `nixos-update --desktop`, `nixos-apps add` twice | run |
| Settings and niri edits after rebuild, rollback, power cut and restart | kept |
| Intel, AMD and NVIDIA hardware, hybrid laptops | **evaluated only** |
| Display after suspend | **not verified**: QEMU's virtual screen does not come back |
| Wi-Fi, Bluetooth, real microphones and speakers, battery, screen sharing | **not tested**: needs hardware |

## What the automated tests cannot show

CI evaluates and builds; it does not log in. Whether the desktop appears and its
keys work has to be seen in a virtual machine or on hardware. That matters
here: see "Found by installing 2.0 in a virtual machine" in [AUDIT.md](AUDIT.md).
