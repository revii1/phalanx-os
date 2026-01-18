# Phalanx OS

> **The opposable thumb driven cyberdeck experience.**

![Build Status](https://img.shields.io/github/actions/workflow/status/TWOJE_USER/phalanx-os/build.yml?branch=main)
![Arch Linux](https://img.shields.io/badge/Base-Arch_Linux_ARM-blue)
![Target](https://img.shields.io/badge/Target-uConsole_CM5-red)

**Phalanx OS** is a specialized, TUI-first Arch Linux distribution crafted exclusively for the [ClockworkPi uConsole](https://www.clockworkpi.com/uconsole) (CM5/RPi5). It rejects the mouse in favor of a lightning-fast, keyboard-driven workflow optimized for handheld use.

Built for hackers, sysadmins, and cyberdeck enthusiasts who live in the terminal.

## Core Philosophy

* **Thumb-Driven Ergonomics:** Every action, from window management to system control, is mapped to be accessible while holding the device with two hands. No gymnastics required.
* **TUI Supremacy:** Graphical interfaces are bloat. We use the fastest, Rust-based terminal tools (Yazi, Helix, Fuzzel) to get the job done instantly.
* **Tiling by Default:** `Sway` manages your screen real estate. 720p is small; we don't waste a single pixel on window decorations.
* **Immutable-ish Build:** The entire OS image is built via Docker/GitHub Actions. Infrastructure as Code.

## The Stack

| Component | Choice | Reason |
| :--- | :--- | :--- |
| **Kernel** | `linux-clockworkpi` | Full hardware support for CM5, Screen, Battery & AIO v2. |
| **WM** | **Sway** | Wayland-native, lightweight, rock-solid tiling. |
| **Shell** | **Zsh** | Configured for speed. |
| **Launcher** | **Fuzzel** | Minimalist, keyboard-centric application launcher. |
| **Files** | **Yazi** | Blazing fast async file manager written in Rust. |
| **Editor** | **Helix** | Modal editing modernized. Post-Vim. |
| **Browser** | **Carbonyl** | Chromium rendering in the terminal (yes, really). |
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

Out-of-the-box support for [HackerGadgets AIO v2](https://hackergadgets.com/) expansion. The kernel is patched to support:
* Hardware formatted text rotation.
* Expansion GPIO headers.
* Hardware-accelerated rotation (via `cmdline.txt`).

## Building the Image

You can build the image locally using Docker (works on macOS M1/M2/M3 and Linux).

### Prerequisites
* Docker Desktop / Docker Engine
* Make

### Build Command
```bash
make build
```

This will spin up a privileged container, bootstrap Arch Linux ARM, inject the ClockworkPi kernel, apply the overlay configs, and spit out a uconsole.img.zip ready for flashing.

## Installation
1. Grab the latest release from Actions or build it locally.
2. Flash uconsole.img to a microSD card (16GB+) using BalenaEtcher.
3. Insert into uConsole and boot.
4. Login: uconsole / uconsole

## Contributing

Pull requests are welcome. Whether it's a better Sway config, a new uCommander script, or kernel tweaks for the AIO module.

---

*Phalanx OS is a community project and is not affiliated with ClockworkPi.*