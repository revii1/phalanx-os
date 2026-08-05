# Phalanx OS

> **The opposable thumb driven cyberdeck experience.**

![Debian](https://img.shields.io/badge/Base-Debian_13_Trixie-red)
![Target](https://img.shields.io/badge/Target-uConsole_CM5-red)

**Phalanx OS** is a specialized, TUI-first environment crafted exclusively for the [ClockworkPi uConsole](https://www.clockworkpi.com/uconsole) (CM5/RPi5). It rejects the mouse in favor of a lightning-fast, keyboard-driven workflow optimized for handheld use.

It is not a distro image. It is one script plus a dotfiles tree: you flash [ak-rex's ClockworkPi Debian image](https://images.ak-rex.com/), run `install.sh`, and the machine turns into Phalanx OS.

Built for hackers, sysadmins, and cyberdeck enthusiasts who live in the terminal.

## Core Philosophy

* **Thumb-Driven Ergonomics:** Every action, from window management to system control, is mapped to be accessible while holding the device with two hands. No gymnastics required.
* **TUI Supremacy:** Graphical interfaces are bloat. We use the fastest, Rust-based terminal tools (Yazi, Helix, Fuzzel) to get the job done instantly.
* **Tiling by Default:** `Sway` manages your screen real estate. 720p is small; we don't waste a single pixel on window decorations.
* **Stand on Shoulders:** We do not maintain a kernel, and we do not maintain an image either. ak-rex's Debian build already solves hardware support; we layer an environment on top of a stock install.
* **The Repo Is the Config:** Dotfiles are symlinked out of the clone, not copied into it. Editing `~/.config/sway/config` on the device edits this repository. `git pull` is an update.

## The Stack

| Component | Choice | Reason |
| :--- | :--- | :--- |
| **Base** | ak-rex ClockworkPi Debian 13 (Trixie) lite | Maintained uConsole image: patched kernel, DT overlays, audio quirks. |
| **Kernel** | `7.1.4-v8+` (ClockworkPi/RPi) | Full hardware support for CM5, Screen, Battery & AIO v2. |
| **WM** | **Sway** | Wayland-native, lightweight, rock-solid tiling. |
| **Bar** | **Waybar** | 24 px of battery, signal, brightness and load. Toggles away with `Alt + B`. |
| **Shell** | **Zsh** | Configured for speed. |
| **Launcher** | **Fuzzel** | Minimalist, keyboard-centric application launcher. |
| **Files** | **Yazi** | Blazing fast async file manager written in Rust. |
| **Editor** | **Helix** | Modal editing modernized. Post-Vim. |
| **Audio** | **PipeWire** | With `pulsemixer` as the TUI mixer. |
| **Network** | **NetworkManager** | With `nmtui` for easy Wi-Fi connections. |

## Installation

### 0. Repair the base image first

**The published ak-rex `.img.xz` does not boot as-is.** The archive is fine, but
the ext4 root filesystem inside it has a zeroed primary superblock (only the
backups survive). That image carries no initramfs, so the kernel mounts root
directly, fails, and panics before the DSI panel is ever lit - a uConsole
flashed with the untouched image shows nothing but a black screen, with no
message, because the RPi bootloader never drives the DSI panel in the first
place.

```bash
./tools/prepare-image.sh
```

Downloads the image (cached in `build/cache/`), restores the superblock from
backup 32768, checks that the result mounts, and writes
`build/ClockworkPi-Debian-13-Trixie-lite-7.1.4-repaired.img.xz`. Needs Docker on
macOS - it borrows a Linux container for `losetup`/`e2fsck` - and ~4 GB free.

### 1. Flash it

Flash the **repaired** image to the SD card or eMMC with Raspberry Pi Imager.
This is a pi-gen image whose cloud-init files are all still commented out, so it
defines **no user account** - open *Edit settings* and set at least:

| Setting | Why |
| :--- | :--- |
| Username + password | `install.sh` configures *the account you run it from*; without one the first boot lands in the user-creation wizard |
| Wi-Fi (SSID, password, country) | `install.sh` pulls packages and upstream releases from the network |
| Enable SSH | your only way in if the panel stays dark - it tells "not booting" apart from "booting, no display" |
| Locale / keyboard | the Sway config sets `xkb_layout pl`, the console does not |

Imager's customisation only writes to the FAT boot partition, so it does not
undo the repair. Flashing to eMMC: remember to put the `nRPIBOOT` jumper back
before rebooting.

### 2. Install Phalanx

Boot, log in, then as your normal user:

```bash
sudo apt update && sudo apt install -y git
git clone https://github.com/TWOJE_USER/phalanx-os.git ~/phalanx-os
~/phalanx-os/install.sh
sudo reboot
```

You come back up auto-logged in on tty1 with Sway running.

**Keep the clone.** The dotfiles in `$HOME` are symlinks into it - delete it and you delete your config.

### What the installer does

`install.sh` runs as your user, calls `sudo` where it needs to, and is safe to
re-run. Four stages, in order:

| Stage | What |
| :--- | :--- |
| `packages` | `apt install` everything in `packages.list`. |
| `tools` | **yazi**, **helix** and **JetBrainsMono Nerd Font** from upstream releases - Debian trixie packages none of them. Versions pinned at the top of `install.sh`. |
| `dotfiles` | Symlinks every file under `dotfiles/` to the matching path in `$HOME`. Anything already there is moved aside to `<name>.bak-<timestamp>`. |
| `system` | tty1 autologin for *your* user, `phalanx.txt` boot tweaks, service fixes, login shell → zsh, hardware groups. |

Run a single stage by naming it:

```bash
./install.sh dotfiles          # after adding new config files
./install.sh tools --force     # reinstall yazi/helix/fonts at the pinned versions
./install.sh --help
```

Notes on the `system` stage, all inherited from what the base image does and
doesn't do:

* **`getty@tty1` is enabled explicitly.** The base image has no
  `getty.target.wants` at all, `getty-static.service` is skipped because dbus is
  installed, and logind only spawns a getty once you switch VTs by hand. Without
  this the boot completes and then sits at the last systemd message, forever.
* **`NetworkManager-wait-online` is disabled** - it otherwise fails red after a
  90 s timeout on a device with no network configured yet.
* **`userconfig.service`** (the Raspberry Pi first-boot user wizard on tty8) is
  disabled, since you already have an account.
* **`config.txt` is not replaced.** It carries the per-model ClockworkPi
  overlays, so we only append `include phalanx.txt` to it and keep our tweaks in
  that separate file - firmware upgrades don't fight us.

If Sway ever fails to start, `.zprofile` deliberately does not `exec` it: you
get a shell on tty1 and the reason in `~/.local/state/sway.log`.

## Thumb Controls (The "uCommander")

We introduced a modal menu system called **uCommander**. Instead of memorizing complex `Ctrl+Alt+Shift` combos, just tap **`Ctrl + Space`**:

* **`Ctrl + Space`** -> Opens **uCommander** (Global Action Menu)
    * `s` -> **System** (Wi-Fi, Audio, Bt)
    * `p` -> **Power** (Shutdown, Reboot)
    * `f` -> **Files** (Quick jump to dirs)
    * `a` -> **Apps** (Launcher)
    * `w` -> **Window** (Float, split, fullscreen, bar)
* **`Alt + Enter`** -> Spawn Terminal
* **`Alt + Backspace`** -> Kill Window
* **`Alt + D`** -> Fuzzel launcher
* **`Alt + B`** -> Show/hide the status bar

## Navigation: the D-Pad is two axes

One rule, and the rest follows from it:

> **Horizontal moves between windows. Vertical moves between screens.**
> **Shift turns "go there" into "take this window there".**

| | `Alt` | `Alt + Shift` |
| :--- | :--- | :--- |
| **`←` `→`** | previous / next window | move the window within the screen |
| **`↑` `↓`** | previous / next screen | send the window there, and follow it |
| **`Tab`** | back to the last screen | |
| **`1`..`4`** | jump to screen 1-4 | send the window to screen 1-4 |

Both axes sit under one thumb, and neither needs a second modifier.

Windows are **tabbed**, not tiled (`workspace_layout tabbed`). Two terminals
side by side on a 1280x720 panel are two terminals nobody can read - as tabs
each one gets the full screen, and the tab strip is the list of what is open.
That is also what makes `Alt + ←/→` mean something once you have three windows.

When you do want two things at once:

| Key | |
| :--- | :--- |
| `Alt + V` | put the *next* window beside this one instead of behind it |
| `Alt + Shift + V` | fold them back into tabs |
| `Alt + F` | fullscreen (tab strip and bar included) |
| `Alt + Space` | float / unfloat |
| `Alt + S` / `Alt + Shift + S` | pull from / hide to the scratchpad |

`Alt + Shift + Up/Down` deliberately follows the window to its new screen -
a window leaving while the screen stays put is the one thing that always feels
broken. `focus_follows_mouse` is off, because the trackball sits exactly where
your thumb rests.

### Why Alt, and why Ctrl only for uCommander

**Super is not a key on this machine** - it is `Fn` plus another key, a two-hand
chord on a device you hold in two hands. So it is gone.

Everything else sits on **`Alt`**, and only uCommander is on **`Ctrl + Space`**,
the most reachable chord on the uConsole keyboard. This split is deliberate:
Sway *grabs* a bound key, and the application under it never sees it again. Put
the whole set on `Ctrl` and this being a terminal-first system stops being true
- `Ctrl+D` no longer sends EOF to zsh, `Ctrl+B` no longer pages up in Helix,
`Ctrl+Shift+C` no longer copies in foot. On `Alt` the only casualty is the
emacs-style word motions (`Alt+b` / `Alt+f` / `Alt+d`) at the zsh prompt.

`Ctrl + Space` itself is free: it sends `^@` (set-mark), which nothing in this
userland binds.

The modifier is one line - `set $mod Mod1` at the top of
`dotfiles/.config/sway/config`. Swap it for `Mod4` if you ever add an external
keyboard with a real Super key.

## Status Bar

Waybar sits at the top of the screen: workspaces and the focused window on the
left, CPU / RAM / temperature / brightness / volume / Wi-Fi / battery / clock on
the right, and a `≡` button on the far left that opens uCommander.

Every module is built into waybar - no polling scripts - and every click lands
in the TUI that owns it: network → `nmtui`, volume → `pulsemixer` (right-click;
left-click mutes), CPU and RAM → `btop`. Scrolling over the brightness or
volume module changes it.

24 px is a lot on a 720 px-tall panel, so `Alt + B` sends waybar `SIGUSR1` and it
disappears until you ask for it back. Sway starts it through
`~/.local/bin/ubar`, which replaces any running instance - reloading the config
never leaves you with two bars - and logs to `~/.local/state/waybar.log`.

Colours live in `dotfiles/.config/waybar/style.css`: black, white, and the same
`#ff0055` fuzzel and the zsh prompt use.

## HackerGadgets AIO v2 Support

Out-of-the-box support for [HackerGadgets AIO v2](https://hackergadgets.com/) expansion, inherited from the ClockworkPi kernel and device-tree overlays in the base image:
* Hardware formatted text rotation.
* Expansion GPIO headers.
* Hardware-accelerated rotation.

## Repository Layout

```
install.sh        the installer - packages | tools | dotfiles | system
tools/            host-side helpers (prepare-image.sh: fixes the base image)
packages.list     plain apt names, # comments allowed
dotfiles/         mirrors $HOME, symlinked file by file
  .zshrc .zprofile
  .config/sway/config
  .config/waybar/config.jsonc  style.css
  .config/fuzzel/fuzzel.ini
  .local/bin/ucommander  ubar
system/           files that need root, installed (not linked)
  boot/firmware/phalanx.txt
  etc/systemd/system/getty@tty1.service.d/autologin.conf.in
```

### Customizing

* **Packages** -> add a line to `packages.list`, re-run `./install.sh packages`.
* **Dotfiles** -> edit them in `$HOME` (you're editing the clone) and commit. New
  files need one `./install.sh dotfiles` to get linked.
* **Boot parameters** -> `system/boot/firmware/phalanx.txt`.
* **Upstream tool versions** -> `YAZI_VERSION`, `HELIX_VERSION`,
  `NERD_FONTS_VERSION` at the top of `install.sh`.

Symlinked dotfiles are only per-file, on purpose: `~/.config` stays yours, and
configs we don't ship (foot, yazi themes, ...) are never touched.

## Credits

* [ak-rex](https://images.ak-rex.com/) - the ClockworkPi Debian base image this is built on.
* [ClockworkPi](https://www.clockworkpi.com/) - the hardware.

## Contributing

Pull requests are welcome. Whether it's a better Sway config, a new uCommander script, or kernel tweaks for the AIO module.

---

*Phalanx OS is a community project and is not affiliated with ClockworkPi.*
