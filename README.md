# Phalanx OS

> **The opposable thumb driven cyberdeck experience.**

![Build Status](https://img.shields.io/github/actions/workflow/status/TWOJE_USER/phalanx-os/build.yml?branch=main)
![Debian](https://img.shields.io/badge/Base-Debian_13_Trixie-red)
![Target](https://img.shields.io/badge/Target-uConsole_CM5-red)

**Phalanx OS** is a specialized, TUI-first Debian distribution crafted exclusively for the [ClockworkPi uConsole](https://www.clockworkpi.com/uconsole) (CM5/RPi5). It rejects the mouse in favor of a lightning-fast, keyboard-driven workflow optimized for handheld use.

Built for hackers, sysadmins, and cyberdeck enthusiasts who live in the terminal.

## Core Philosophy

* **Thumb-Driven Ergonomics:** Every action, from window management to system control, is mapped to be accessible while holding the device with two hands. No gymnastics required.
* **TUI Supremacy:** Graphical interfaces are bloat. We use the fastest, Rust-based terminal tools (Yazi, Helix, Fuzzel) to get the job done instantly.
* **Tiling by Default:** `Sway` manages your screen real estate. 720p is small; we don't waste a single pixel on window decorations.
* **Stand on Shoulders:** We do not maintain a kernel. The image is built on top of [ak-rex's ClockworkPi Debian image](https://images.ak-rex.com/), which already solves hardware support, and layers our environment on top.
* **Immutable-ish Build:** The entire OS image is built via Docker/GitHub Actions. Infrastructure as Code.

## The Stack

| Component | Choice | Reason |
| :--- | :--- | :--- |
| **Base** | ak-rex ClockworkPi Debian 13 (Trixie) | Maintained uConsole image: patched kernel, DT overlays, audio quirks. |
| **Kernel** | `7.1.4-v8+` (ClockworkPi/RPi) | Full hardware support for CM5, Screen, Battery & AIO v2. |
| **WM** | **Sway** | Wayland-native, lightweight, rock-solid tiling. |
| **Shell** | **Zsh** | Configured for speed. |
| **Launcher** | **Fuzzel** | Minimalist, keyboard-centric application launcher. |
| **Files** | **Yazi** | Blazing fast async file manager written in Rust. |
| **Editor** | **Helix** | Modal editing modernized. Post-Vim. |
| **Audio** | **PipeWire** | With `pulsemixer` as the TUI mixer. |
| **Network** | **NetworkManager** | With `nmtui` for easy Wi-Fi connections. |

## Thumb Controls (The "uCommander")

We introduced a modal menu system called **uCommander**. Instead of memorizing complex `Ctrl+Alt+Shift` combos, just tap the **Super (◆)** key:

* **`◆ + Space`** -> Opens **uCommander** (Global Action Menu)
    * `s` -> **System** (Wi-Fi, Audio, Bt)
    * `p` -> **Power** (Shutdown, Reboot)
    * `f` -> **Files** (Quick jump to dirs)
    * `a` -> **Apps** (Launcher)
* **`◆ + Enter`** -> Spawn Terminal
* **`◆ + Backspace`** -> Kill Window
* **`◆ + D-Pad`** -> Move Focus

## HackerGadgets AIO v2 Support

Out-of-the-box support for [HackerGadgets AIO v2](https://hackergadgets.com/) expansion, inherited from the ClockworkPi kernel and device-tree overlays in the base image:
* Hardware formatted text rotation.
* Expansion GPIO headers.
* Hardware-accelerated rotation.

## Building the Image

The build takes ak-rex's image, grows it, installs our packages inside a chroot and lays the `overlay/` tree on top. Nothing is bootstrapped from scratch.

### Prerequisites
* Docker Desktop / OrbStack / Docker Engine
* Make
* ~10 GB free disk space

### Build Command
```bash
make build
```

Output: `build/phalanx-os.img.xz`.

Useful knobs:

```bash
make build IMG_SIZE=8G          # bigger build image (root auto-expands on first boot anyway)
make shell                      # interactive builder container
make clean                      # drop the artifact + scratch volume, keep the base image download
make distclean                  # drop everything
```

### What the build actually does

`scripts/build.sh` (host side) and `scripts/chroot-setup.sh` (inside the rootfs):

1. Download + verify ak-rex's `.img.xz` (cached in `build/cache/`).
2. Grow the file to `IMG_SIZE` and extend partition 2 to fill it.
3. **Repair the root filesystem.** The published base image ships with a zeroed
   primary ext4 superblock, so it will not mount as-is; the build restores it
   from backup superblock 32768 before doing anything else.
4. Mount, apply `overlay/`, chroot, install `packages.list`.
5. Install what Debian trixie does not package: **yazi** (upstream `.deb`),
   **helix** (upstream tarball into `/opt/helix`) and **JetBrainsMono Nerd Font**.
   Versions are pinned at the top of `scripts/chroot-setup.sh`.
6. Create the `uconsole` user and **enable `getty@tty1`**. The base image ships
   with no `getty.target.wants` at all, so without this the boot completes and
   then sits at the last systemd message with no login prompt, forever.
7. Turn off `NetworkManager-wait-online.service`, which otherwise fails red
   after a 90 s timeout on a device with no network configured yet.
8. Set up tty1 autologin, then compress.

If Sway ever fails to start, `.zprofile` deliberately does not `exec` it: you
get a shell on tty1 and the reason in `~/.local/state/sway.log`.

The build runs in an **arm64** container, so on Apple Silicon and on the
`ubuntu-24.04-arm` CI runner the chroot executes natively - no qemu, no binfmt
registration. On an amd64 builder it falls back to `qemu-aarch64-static`, which
requires `binfmt_misc` on the host.

### Customizing

* **Packages** -> `packages.list` (plain apt names, `#` comments allowed).
* **Dotfiles / system files** -> `overlay/`, copied verbatim onto the rootfs.
  `overlay/boot/firmware/` lands on the FAT boot partition.
* **Boot parameters** -> `overlay/boot/firmware/phalanx.txt`. The vendor
  `config.txt` is left alone and only gets an `include phalanx.txt` appended,
  so firmware upgrades don't fight us.
* **User / hostname / upstream versions** -> variables at the top of
  `scripts/chroot-setup.sh` (`PHALANX_USER`, `PHALANX_PASS`, `PHALANX_HOST`,
  `YAZI_VERSION`, `HELIX_VERSION`, `NERD_FONTS_VERSION`, `LOCK_BASE_USER`).

### Accounts

The image ships one login: **`uconsole` / `uconsole`** (sudo, autologin on tty1).

The base image's own `pi` account is kept for its files but its password is
locked (`LOCK_BASE_USER=0` in `scripts/chroot-setup.sh` keeps it usable), and
the Raspberry Pi first-boot user wizard (`userconfig.service`) is disabled since
we create the user at build time. **Change the password on first boot.**

## Installation
1. Grab the latest release from Actions or build it locally.
2. Flash `phalanx-os.img.xz` to a microSD card (16GB+) using BalenaEtcher or `rpi-imager` (both read `.xz` directly).
3. Insert into uConsole and boot. The root partition expands to the full card on first boot.
4. tty1 auto-logs in as `uconsole` and starts Sway. Password: `uconsole`.

## Credits

* [ak-rex](https://images.ak-rex.com/) - the ClockworkPi Debian base image this is built on.
* [ClockworkPi](https://www.clockworkpi.com/) - the hardware.

## Contributing

Pull requests are welcome. Whether it's a better Sway config, a new uCommander script, or kernel tweaks for the AIO module.

---

*Phalanx OS is a community project and is not affiliated with ClockworkPi.*
