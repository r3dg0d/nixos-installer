# Audit of installer 0.1, and what 2.0 does instead

What was wrong in the scripts before 2.0 (`install.sh`, `post-install.sh`,
`apps.sh`), and what testing 2.0 in virtual machines turned up. "How it is
known" is **read** (follows from the code), **run** (seen happening) or
**test** (a regression test fails without the fix).

## Bugs in 0.1

| # | Severity | Bug and cause | Fix | Known / checked by |
|---|---|---|---|---|
| 1 | Critical | The default desktop could not be installed: `--rice` imported `nix/rice.nix` from the dotfiles, which no longer has it. `nixos-install` failed after the disk was erased. | Desktop modules live in this repository; the dotfiles are a pinned flake input. The whole system is evaluated **before** the disk is touched. | read; `install.bats` "a configuration that does not evaluate stops before the disk is touched"; VM |
| 2 | Critical | `swapoff -a`, `umount -R /mnt` and closing `cryptroot` applied to things the installer had not set up. | Only mounts and mappings the installer opened itself are closed; anything else is an error. | read; `disk.bats` |
| 3 | Critical | The disk with the running system, mounted disks, LVM and RAID members, read-only and too small disks could be chosen. | Each is refused with the reason, before the summary. | read; `disk.bats` |
| 4 | High | The disk was not checked again between choosing and erasing it, so a replugged device could take its name. | Size, model, serial and kernel sequence number are compared just before erasing. | read; `disk.bats` |
| 5 | High | No clean-up after a failure or Ctrl+C: mounts and mappings stayed, and a second attempt failed. | One exit handler for every path; starting again works. | read; `install.bats` "Ctrl+C…" |
| 6 | High | Passwords as arguments (`--password`, `--luks-password`) are visible to every process and end up in sudo's log. | Refused, with the alternative: prompt, `--password-file`, or a variable. | read; `options.bats` |
| 7 | High | A failing `chpasswd` was only a warning, leaving a system nobody can log in to. | The account is checked in the installed system; the installation fails otherwise. | read; `install.bats` "a system whose password did not arrive…" |
| 8 | High | The password hash was written below `/etc/nixos`. A flake there is copied to the world-readable Nix store. | The password is set inside the new system and is in no configuration file. | read; `install.bats` "passwords and hashes stay out of…" |
| 9 | High | A clone that failed fell back to a bare desktop without saying so. | A missing part of the desktop is an error before the disk is touched. | read; `install.bats` |
| 10 | High | `install.sh` could be pinned, but fetched `post-install.sh` and `apps.sh` from the moving `main`. | One commit is resolved, downloaded whole and run; it is also what `/etc/nixos` keeps. | read; `options.bats` "a pipe is enough…" |
| 11 | High | No GPU support, and the newest kernel by default, which NVIDIA's module often does not build for. | GPUs are detected by PCI ID; the LTS kernel is the default. | read; `hardware.bats`, flake checks |
| 12 | Medium | `uid = 1000` and `chown 1000:100` were hard-coded. | NixOS assigns the ID, ownership goes by name. | read; `install.bats` |
| 13 | Medium | GRUB's device was recorded as `/dev/sdX`, which changes between boots. | `/dev/disk/by-id/…` | read; `install.bats`; VM (BIOS) |
| 14 | Medium | One value for the console keymap and the XKB layout, though they have different names (`uk`, `gb`), and the password was typed before the layout applied. | One XKB layout for both; it is loaded before the password prompt. | read; `install.bats` |
| 15 | Medium | Time zone, locale and layout were not checked, and failed after the disk was erased. An option without its value stopped with "unbound variable". | All values are checked when they are given. | read; `options.bats` |
| 16 | Medium | A dry run wrote to predictable names in `/tmp` and needed root. | Private temporary files; works without root and off NixOS. | read; `install.bats` |
| 17 | Medium | First boot built every public repository and ran `nixos-rebuild`, by editing Nix files with `sed` and reading JSON with `awk`. | Curated, pinned lists; choices are data in `apps.json`; each item is built before switching, and one that fails is left out. | read; `apps.bats` |

## Found by installing 2.0 in a virtual machine

Evaluation and builds passed with all of these present.

| # | Severity | Problem and cause | Fix |
|---|---|---|---|
| A | Critical | The first login had **no bar, launcher or panels**. iNiR downloads its panels on first start from a catalogue that serves only the newest versions; those now need iNiR 3.2.1, and the dotfiles pin 3.1.1. Every pinned iNiR breaks like this in time. | The catalogue is pinned too and built into the system (`nix/inir-hub.nix`). The packages have the same SHA-256 as the published ones. First login no longer needs the network for them. |
| B | High | The first catalogue revision tried claims iNiR 3.1.1 and uses a property that only exists in 3.1.2, so the bar did not load. | Pinned to the last revision written against this iNiR. `desktop-doctor` reports panels that do not load. |
| C | High | Ghostty closed at once in a virtual machine: it needs OpenGL 4.3, virtual GPUs offer less. | In virtual machines, and only there, Ghostty draws on the CPU. |
| D | High | iNiR's first start put its own defaults in place of every setting prepared here, covered the desktop with its five-step setup and replaced the wallpaper. | The prepared `config.json` is complete and marked as set up, and `nix/patches/inir-keep-seeded-settings.patch` makes iNiR keep it. |
| E | Medium | iNiR could not store credentials in the keyring: `secret-tool` was missing. | `libsecret` is installed. |
| F | Medium | niri does not draw without 3D acceleration, so a VM without it shows a black screen after login. | The installer says so before installing. |
| G | Low | The generated `flake.lock` was rewritten at the first update. | It is generated in the form Nix writes. |
| H | Low | `Alt+Print` did nothing with a PS/2 keyboard, which many laptops have inside: the kernel keeps that combination for SysRq. It works with USB keyboards. | `Shift+Print` does the same everywhere. SysRq stays as it is. |
| I | High | One download answered with a temporary error 503 ended the installation, after the disk had been erased. A local binary cache had hidden it in earlier runs. | Failed downloads are tried again, up to three times; Nix keeps what it has. Other failures stop at once. iNiR's OCR data, eight files that only GitHub has, is now chosen with `ocrLanguages` and defaults to English, which the NixOS cache has. |
| J | High | The chosen keyboard layout was not loaded before the password was typed: under `sudo`, the installer runs on a terminal of its own and did not recognise the console. The password could then not be typed at the login screen. | The console is found through the parent processes. In a graphical terminal, which cannot be changed, the installer says so. |
| K | Low | After a failure the installer showed the end of the log, which with Nix are consequences, not the cause. | It shows the first error. |
| L | Medium | Ctrl+C during the installation left Nix running and `/mnt` in use, so the next attempt refused the disk. | The installer ends everything `nixos-install` started, waits for it, and then unmounts. |
| M | High | With 6 GiB of memory the installation froze: the live system has no swap and keeps its files in memory, and NiriCapture is compiled next to Nix. | Below 12 GiB, a swap file on the new system is used until the installer ends, and fewer compilers run at once. |
