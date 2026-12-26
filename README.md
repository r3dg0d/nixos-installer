# nixos-installer

Installs NixOS 26.11 with a complete desktop from the official live ISO:
[niri](https://github.com/niri-wm/niri), the [iNiR](https://github.com/snowarch/inir)
shell and [NiriCapture](https://github.com/r3dg0d/NiriCapture), as configured in
[r3dg0d's dotfiles](https://github.com/r3dg0d/dotfiles). You answer a few
questions, reboot, and log in to a desktop that is ready to use.

![The desktop after the first login](docs/screenshots/desktop.png)

<sub>All pictures are from systems installed by this script in a virtual machine.</sub>

> [!WARNING]
> **The installer erases the whole disk you choose**, including other systems
> on it. There is no dual boot on the same disk. It shows the disk and what is on it, and
> starts only after you type the disk's name. Back up first.

## What you get

- **niri**, a scrolling tiling Wayland compositor, started from an SDDM login screen
- **iNiR**: bar, dock, launcher, notifications, quick settings, lock screen, wallpapers and settings
- **NiriCapture**: screenshots with annotation, and screen recording
- **Ghostty**, Firefox, Nautilus, and viewers for pictures, PDFs and video
- Sound (PipeWire), Wi-Fi and Bluetooth, removable drives, screen sharing, a keyring, power profiles
- Drivers for Intel, AMD and NVIDIA graphics, chosen by what is in the machine
- Your system as files in `/etc/nixos`, with pinned versions and a way back to every earlier state

The Basalt wallpaper, the Bibata cursor, WhiteSur and Papirus icons, and the JetBrains Mono and
Google Sans Flex fonts come set up. After the first login the settings are yours: the
desktop's own settings write to them, and updates do not overwrite them.

## Before you start

| | |
|---|---|
| Processor | 64-bit Intel or AMD (`x86_64`) |
| Memory | 4 GiB or more; the desktop was tested with 6 GiB |
| Disk | 12 GiB for `minimal`, 40 GiB for `desktop`, and 5 GiB more for each group of applications |
| Firmware | UEFI or BIOS. **Secure Boot has to be off** |
| Network | Needed during the installation; several GiB are downloaded |
| ISO | NixOS **26.11**, minimal or graphical |

1. Download the [NixOS 26.11 ISO](https://nixos.org/download/) and compare its checksum.
2. Write it to a USB stick, for example with [Impression](https://apps.gnome.org/Impression/),
   [Ventoy](https://www.ventoy.net/) or `dd`.
3. Start the computer from the stick. In the graphical ISO, close the Calamares installer and
   open a terminal.
4. Connect to the network. A cable works on its own; for Wi-Fi run `nmtui`.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/r3dg0d/nixos-installer/main/install.sh | sudo bash
```

It asks what to install, for the disk, your keyboard, language and time zone, and for a name and
password. It then shows a summary, and checks that the complete system can be put together. The
disk is untouched until you confirm after that.

![The summary before anything is erased](docs/screenshots/installer-summary.png)

### Look first

Read the script, and see what it would do without changing anything:

```bash
curl -fsSL https://raw.githubusercontent.com/r3dg0d/nixos-installer/main/install.sh -o install.sh
less install.sh
sudo bash install.sh --dry-run
```

### An exact version

`install.sh` settles on one commit and takes everything from it. To choose the commit yourself:

```bash
rev=<full commit ID>
curl -fsSL https://raw.githubusercontent.com/r3dg0d/nixos-installer/$rev/install.sh | sudo NI_REF=$rev bash
```

### Without questions

```bash
sudo bash install.sh --defaults --disk /dev/nvme0n1 --confirm-wipe /dev/nvme0n1 \
  --user alex --password-file /root/password
```

`--confirm-wipe` replaces the question and has to name the same disk as `--disk`.

## Profiles

| Profile | Contents |
|---|---|
| `desktop` | the desktop described above; the default |
| `workstation` | the desktop, plus groups of applications you pick |
| `minimal` | a small system with NetworkManager and no graphical desktop |

Groups for `--apps`, also available later through `nixos-apps`:

| Group | Contents |
|---|---|
| `development` | GitHub CLI, Node.js, Python, VSCodium, direnv and Nix tooling |
| `creative` | OBS Studio, GIMP, Krita, Inkscape and Blender |
| `communication` | Equibop (Discord client) and Thunderbird |
| `productivity` | LibreOffice, qBittorrent and Flatpak |
| `gaming` | Steam (proprietary), GameMode, MangoHud, Heroic and Prism Launcher |
| `vr` | WiVRn for standalone headsets, with Steam (proprietary) |

Applications are installed in a second step. If one of them cannot be installed, you still get the
finished desktop, and a message about what is missing.

## Options

Every option can be left out; the installer then asks, or uses the default with `--defaults`.

| Option | Variable | Default | |
|---|---|---|---|
| `--profile NAME` | `NI_PROFILE` | `desktop` | see above |
| `--apps A,B` | `NI_APPS` | none | application groups |
| `--tools A,B` | `NI_TOOLS` | none | r3dg0d's own tools; `nixos-apps list` shows them |
| `--gpu LIST` | `NI_GPU` | `auto` | `nvidia`, `amd`, `intel`, or a list |
| `--terminal NAME` | `NI_TERMINAL` | `ghostty` | or `alacritty`, `foot` |
| `--no-post-install` | | | no optional applications |
| `--disk DEV` | `NI_DISK` | asked | **erased** |
| `--confirm-wipe DEV` | `NI_CONFIRM_WIPE` | asked | |
| `--fs ext4\|btrfs` | `NI_FS` | `ext4` | Btrfs is compressed, with subvolumes `@`, `@home`, `@nix` |
| `--luks`, `--no-luks` | `NI_LUKS` | no | encryption |
| `--luks-password-file F` | `NI_LUKS_PASSWORD` | asked | first line of the file |
| `--swap GB` | `NI_SWAP_GB` | `0` | swap partition; memory is compressed (zram) either way |
| `--user NAME` | `NI_USER` | asked | may use `sudo` |
| `--password-file F` | `NI_PASSWORD` | asked | first line of the file |
| `--password-hash-file F` | `NI_PASSWORD_HASH` | | from `mkpasswd` |
| `--hostname NAME` | `NI_HOSTNAME` | `nixos` | |
| `--timezone TZ` | `NI_TIMEZONE` | `UTC` | for example `Europe/Berlin` |
| `--locale L` | `NI_LOCALE` | `en_US.UTF-8` | |
| `--keymap LAYOUT` | `NI_KEYMAP` | `us` | for example `gb`, `de` |
| `--keymap-variant V` | `NI_KEYMAP_VARIANT` | | for example `dvorak` |
| `--clone-repos` | `NI_CLONE_REPOS=yes` | no | clone all public repositories to `~/src` |
| `--repos A,B` | `NI_REPOS` | | clone only these |
| `--github-user NAME` | `NI_GITHUB_USER` | `r3dg0d` | whose repositories |
| `--dry-run` | | | show everything, change nothing |
| `--defaults` | | | do not ask what has a default |
| `--debug` | | | show commands and Nix traces |
| | `NI_REF` | `main` | revision of this repository |
| | `NI_BOOT_MODE` | detected | `uefi` or `bios` |

There is no `--password`: arguments are visible to every program on the machine.

### Encryption

`--luks` encrypts the system partition with LUKS2, and a swap partition with a new key at every
start. The computer asks for the passphrase before NixOS starts. `/boot` stays readable. **Without
the passphrase the data is gone**; there is no recovery key. Hibernation does not work, because
the swap key is not kept.

## Using the desktop

![The login screen](docs/screenshots/login.jpg)

`Mod` is the Windows key. `Mod+/` shows all shortcuts.

| Keys | |
|---|---|
| `Mod+Space` | applications and search |
| `Mod+T`, `Mod+Return` | terminal |
| `Mod+F`, `Mod+W` | files, browser |
| `Mod+Q` | close the window |
| `Mod+←` `→` `↑` `↓` | move between windows (`Shift` moves the window) |
| `Mod+1` … `9` | workspaces (`Ctrl` moves the column there) |
| `Mod+Tab` | overview |
| `Mod+D`, `Mod+Shift+F`, `Mod+A` | maximise, fullscreen, float |
| `Mod+R`, `Mod+-`, `Mod+=` | column width |
| `Mod+V`, `Mod+N` | clipboard history, quick settings |
| `Mod+,` | settings |
| `Ctrl+Alt+T` | wallpaper |
| `Mod+Shift+W` | switch to another style of iNiR |
| `Mod+Alt+L`, `Mod+Shift+Q` | lock, session menu |

### Screenshots and recordings

| Keys | |
|---|---|
| `Print` | NiriCapture: pick a region, annotate, copy or save |
| `Mod+Print`, `Ctrl+Print` | the whole screen |
| `Shift+Print`, `Alt+Print` | the window (`Alt+Print` does not reach the desktop from many laptop keyboards) |
| `Mod+Alt+R` | start or stop recording the screen |
| `Mod+Alt+Shift+R` | record a region |

Pictures go to `~/Pictures/Screenshots`. iNiR's recording button and these keys control the same
recording, so there is never a second one.

![NiriCapture selecting a region](docs/screenshots/niricapture.png)

### Making it yours

- **Look and behaviour:** `Mod+,`. iNiR keeps this in `~/.config/inir/config.json`.
- **Weather:** iNiR asks an online service for it, and finds your town from your internet address. Turn it off,
  or name a town, in the settings.
- **Displays, input, shortcuts:** the settings above, or `~/.config/niri/config.d/90-user-extra.kdl`.
  Displays configure themselves; the file has an example for changing one.
- **Programs:** `environment.systemPackages` in `/etc/nixos/configuration.nix`, `/etc/nixos/home.nix`
  for your account, then `sudo nixos-rebuild switch`.
- **Reading text from the screen** knows English. For more, set `nixosInstaller.desktop.ocrLanguages`, such as
  `[ "eng" "deu" ]`, in `configuration.nix`.
- **More panels and widgets:** Settings → Hub. It shows those that fit the installed iNiR.

`desktop-reset niri` and `desktop-reset inir` go back to the first settings and keep a copy of yours.

## Looking after the system

```bash
sudo nixos-update              # newer packages, same release
sudo nixos-update --desktop    # and a newer iNiR, NiriCapture and configuration, as tested together
nixos-apps list                # applications you can add
sudo nixos-apps add gaming
desktop-doctor                 # checks the desktop and says what to do
```

`nixos-update` builds everything first. If that fails, the previous versions are put back and the
running system stays as it is.

### Going back

```bash
sudo nixos-rebuild switch --rollback
```

This changes the running system, not the files: the next rebuild applies `/etc/nixos` again, so undo there what
caused the trouble.

If the system does not start, choose an earlier generation in the boot menu (hold `Space` or `Shift`
if the menu does not show). To also return to the versions before the last `nixos-update`:

```bash
sudo cp /etc/nixos/flake.lock.previous /etc/nixos/flake.lock
```

### What is in `/etc/nixos`

| File | |
|---|---|
| `configuration.nix` | your computer: disks, name, language, account, packages |
| `home.nix` | your account's programs and settings |
| `apps.json` | the application groups, changed by `nixos-apps` |
| `hardware-configuration.nix` | detected hardware |
| `flake.nix`, `flake.lock` | where everything comes from, and in which version |
| `vendor/nixos-installer` | the desktop's modules: this repository at the revision that installed you |

Nothing in there refers to the ISO or to temporary files, so the directory is all you need to keep.
It contains no passwords.

## Graphics

| | |
|---|---|
| Intel, AMD | Mesa, with hardware video decoding |
| NVIDIA RTX, GTX 16 and newer | NVIDIA's driver with the open kernel module |
| NVIDIA GTX 750 to GTX 10 | the 580 driver, the last one for these cards |
| Older NVIDIA | nouveau |
| Laptops with Intel or AMD, and NVIDIA | the integrated GPU by default; `nvidia-offload <program>` uses the other |

To change it, edit `nixosInstaller.graphics` in `/etc/nixos/configuration.nix`.

**In a virtual machine**, turn on 3D acceleration, or niri shows a black screen. In virt-manager:
video model Virtio with 3D acceleration, and a Spice display with OpenGL and no listen address.

## When something goes wrong

**The installer stops.** The message says whether the disk was changed. If not, fix the cause and
start again. If it was, starting again is also fine: the installer closes what it opened. The log is
in `/tmp/nixos-installer-log.*`, and in `/var/log/nixos-installer.log` once installed. Passwords
are not in it.

**It refuses the disk.** It is in use: mounted, used for swap, part of LVM or RAID, or what the live
system runs from. The message says which. Close it yourself, for example with `umount`.

**No bar or launcher after logging in.** The first start takes up to half a minute. Then run
`desktop-doctor` in a terminal (`Mod+T`), or `journalctl --user -b -u inir`.

**No desktop at all.** `Ctrl+Alt+F3` gives a text login.

**The system does not start.** Boot the ISO, open the system and repair it from inside:

```bash
sudo cryptsetup open /dev/nvme0n1p2 cryptroot     # only if encrypted; see lsblk for the partition
sudo mount /dev/mapper/cryptroot /mnt             # or the partition; for Btrfs add -o subvol=@
sudo mount -o subvol=@nix /dev/mapper/cryptroot /mnt/nix    # Btrfs only
sudo mount -o subvol=@home /dev/mapper/cryptroot /mnt/home  # Btrfs only
sudo mount /dev/nvme0n1p1 /mnt/boot
sudo nixos-enter
```

## Limits

- One disk, erased completely. No dual boot on it, no manual partitioning, no RAID, no Secure Boot.
- `x86_64` only, and only the NixOS 26.11 ISO. Other releases are not tested.
- Tested in virtual machines. The configurations for Intel, AMD and NVIDIA graphics are evaluated, but have
  not been run on that hardware by the tests. If something is off on yours, please open an issue.
- Everything comes from the internet: there is no offline installation.
- iNiR stays at the version the dotfiles are made for, which is not always the newest.

## Development

```bash
nix develop
tests/lint.sh
bats tests/
nix flake check
```

[docs/TESTING.md](docs/TESTING.md) explains the tests and the virtual machines.
[docs/AUDIT.md](docs/AUDIT.md) lists what was wrong in earlier versions and what fixed it.

The modules work without the installer, as `nixosModules.default` of this flake:

```nix
nixosInstaller.desktop = { enable = true; user = "alex"; };
```

## Credits

- [niri](https://github.com/niri-wm/niri) (GPL-3.0) by Ivan Molodetskikh and contributors
- [iNiR](https://github.com/snowarch/inir) (GPL-3.0) and [its panels](https://github.com/snowarch/inir-hub) by snowarch and contributors, including the ii-pixel login screen
- [NiriCapture](https://github.com/r3dg0d/NiriCapture) (GPL-3.0), a port of [HyprCapture](https://github.com/gfhdhytghd/HyprCapture)
- [r3dg0d/dotfiles](https://github.com/r3dg0d/dotfiles) (MIT), with the Basalt wallpaper
- [NixOS](https://nixos.org) and [Home Manager](https://github.com/nix-community/home-manager)

This repository is under the [MIT License](LICENSE). The programs it installs have their own licenses.
