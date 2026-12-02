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
| **Login** | **greetd + tuigreet** | A TUI login screen on tty1, remembering the last user. Stops the moment you are in - no display manager sits in RAM all session. |
| **WM** | **Sway** | Wayland-native, lightweight, rock-solid tiling. |
| **Bar** | **Waybar** | 24 px of battery, signal, brightness and load. Toggles away with `Alt + B`. |
| **Shell** | **Zsh** | Configured for speed. |
| **Prompt** | **Starship** | One line, ASCII markers, and only the modules this machine has a use for. |
| **Launcher** | **Fuzzel** | Minimalist, keyboard-centric application launcher. |
| **Clipboard** | **wl-clipboard + cliphist** | History that outlives the window you copied from, picked from a Fuzzel list with `Alt + C`. |
| **Files** | **Yazi** | Blazing fast async file manager written in Rust. |
| **Editor** | **Helix** | Modal editing modernized. Post-Vim. |
| **Terminal** | **foot** | Wayland-native, starts instantly, and small enough to configure in one screen. |
| **Audio** | **PipeWire** | With `pulsemixer` as the TUI mixer. |
| **Network** | **NetworkManager** | `wlctl` for one-list Wi-Fi switching, `nmtui` as the fallback that ships with NM itself. |
| **Notify** | **mako** | D-Bus activated: nothing runs until something actually notifies. |
| **Idle** | **swayidle + swaylock** | Dim at 1:30, panel off at 5:00, lock at 10:00. No suspend - the CM5 has none. |
| **Keys** | **keyd** | One-shot modifiers, so no chord needs a second hand. |
| **Radio** | **AIO v2** | Optional: RTL-SDR, LoRa and GPS on switchable rails. |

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

You come back up on the login screen, in your Unix password, and Sway starts.

**Keep the clone.** The dotfiles in `$HOME` are symlinks into it - delete it and you delete your config.

### What the installer does

`install.sh` runs as your user, calls `sudo` where it needs to, and **is also
the updater**. With no arguments it runs every stage below in order and skips
whatever is already in place, so there is no separate command for "just the
dotfiles" or "just the radio board" - the update is always:

```bash
git pull && ./install.sh
```

| Stage | What | Skips when |
| :--- | :--- | :--- |
| `packages` | `apt install` everything in `packages.list`. | Every name is already installed - checked against `dpkg` first, so a no-op run costs no `apt-get update`. |
| `browser` | **LibreWolf**, through its own apt repository. Debian trixie packages no browser here, so LibreWolf's repo is enabled with `extrepo` and the package pulls security updates as ordinary apt ones. | The `librewolf` package is already installed. |
| `tools` | **yazi**, **helix**, **wlctl**, **fzf-tab**, **termtastic** and **JetBrainsMono Nerd Font** from upstream releases - Debian trixie packages none of them. Versions pinned at the top of `install.sh`; wlctl is checked against the SHA-256 upstream publishes next to it. | The pinned version is the installed one. `--force` redoes them anyway. |
| `dotfiles` | Symlinks every file under `dotfiles/` to the matching path in `$HOME`. Anything already there is moved aside to `<name>.bak-<timestamp>`. | The link already points at this clone. Links left over by files *deleted* from the repo are removed. |
| `system` | The login screen (greetd + tuigreet on tty1, the banner, the session), `phalanx.txt` boot tweaks, keyd sticky modifiers, the console palette, service fixes, login shell → zsh, hardware groups. | Each file already has the content it would be given. |
| `aio` | The HackerGadgets AIO v2 expansion - see below. | Included in a default run **only on a machine that already has it**. |

The `aio` stage is the one thing "no arguments does everything" does not apply
to symmetrically, and only in one direction. It switches GPIO rails, claims the
UART and turns off the CM5's internal RTC - reasonable on every update of a
machine with the board fitted, never reasonable on one without. So a default
run carries it along once `aiov2_ctl`, its checkout or the `phalanx-aio.txt`
include exists, and never enables it for the first time unasked. Fit the board,
then run it by name once:

```bash
./install.sh aio               # once, with the expansion board in
```

Naming any stage runs exactly those, in the order you name them:

```bash
./install.sh tools --force     # redo yazi/helix/wlctl/termtastic/fonts at the pinned versions
./install.sh --help
```

Notes on the `system` stage, all inherited from what the base image does and
doesn't do:

* **`getty@tty1` is disabled and `greetd` takes that VT.** The base image has no
  `getty.target.wants` at all, `getty-static.service` is skipped because dbus is
  installed, and logind only spawns a getty once you switch VTs by hand - so
  without *something* claiming tty1 the boot completes and then sits at the last
  systemd message, forever. That something used to be a getty with an autologin
  drop-in; it is the login screen now, and the installer removes the drop-in it
  wrote on earlier runs. Exactly one of the two is ever set up: a getty and
  greetd on one VT read the same keyboard, and the login screen looks frozen.
* **The default target becomes `graphical.target`.** greetd's only `[Install]`
  line is `Alias=display-manager.service`, and `display-manager` is what
  `graphical.target` pulls in - enabling the unit on an image that boots to
  `multi-user.target` would otherwise do nothing at all.
* **`NetworkManager-wait-online` is disabled** - it otherwise fails red after a
  90 s timeout on a device with no network configured yet.
* **`userconfig.service`** (the Raspberry Pi first-boot user wizard on tty8) is
  disabled, since you already have an account.
* **`config.txt` is not replaced.** It carries the per-model ClockworkPi
  overlays, so we only append `include phalanx.txt` to it and keep our tweaks in
  that separate file - firmware upgrades don't fight us.

If Sway ever fails to start, neither path `exec`s it: `/usr/local/bin/phalanx-session`
prints the tail of `~/.local/state/sway.log` on the VT and waits for Enter
before handing the machine back to the greeter, and `.zprofile` (the no-greetd
fallback) drops you to a shell on tty1 with the same log.

**`~/.local/bin` has to be on `PATH` before Sway starts**, and there are two
files that make sure of it because there are two ways in. Sway hands its
environment to everything it spawns, so a `PATH` fixed up later - from
`.zshrc`, say - lands *after* the compositor already has one, and waybar, the
menus and anything they launch run without it. That failure is invisible: the
menu opens, the entry highlights, and nothing happens.

* **`.zshenv`, not `.zshrc`**, on the autologin path: zsh reads `.zshenv` →
  `.zprofile` → `.zshrc`, and `.zprofile` is what starts Sway.
* **`/usr/local/bin/phalanx-session`** on the greetd path, which reads *none* of
  those: greetd runs the session as `/bin/sh -c`, sourcing `/etc/profile` and
  `~/.profile` and nothing else. The three exports at the top of that script are
  `.zprofile`'s, kept in step by hand.

## Thumb Controls (The "uCommander")

We introduced a modal menu system called **uCommander**. Instead of memorizing complex `Ctrl+Alt+Shift` combos, just tap **`Ctrl + Space`**:

* **`Ctrl + Space`** -> Opens **uCommander** (Global Action Menu)
    * `s` -> **System** (Wi-Fi, Audio, Bt)
    * `p` -> **Power** (Lock, auto-dim on/off, Shutdown, Reboot)
    * `f` -> **Files** (Quick jump to dirs)
    * `a` -> **Apps** (Launcher)
    * `c` -> **Clipboard** (Paste from history, delete an entry, wipe it)
    * `w` -> **Window** (Float, split, fullscreen, bar)
    * `r` -> **Radio** (AIO v2: SDR, LoRa, GPS, power rails) - only with the board
    * `h` -> **Help** (the key list below)
* **`Alt + H`** -> **The cheat sheet**, floated over whatever you were doing
* **`Alt + Enter`** -> Spawn Terminal
* **`Alt + Backspace`** -> Kill Window
* **`Alt + D`** -> Fuzzel launcher
* **`Alt + C`** -> Clipboard history
* **`Alt + L`** -> Lock the screen
* **`Alt + R`** -> Radio menu, straight to it
* **`Alt + B`** -> Show/hide the status bar
* **`Alt + P`** -> Screenshot (`Alt + Shift + P` for a region you drag)
* **`Alt + N`** -> Dismiss a notification (`Alt + Shift + N` for all of them)

Volume and brightness are not on `Alt` at all - the keyboard already has the
keys, and a chord would only be a second way to press them. They are bound by
their `XF86` keysym, so what you press is whatever your keyboard firmware
sends. On the stock firmware that is the volume key; on
[ClusterM's firmware](https://github.com/ClusterM/uconsole-keyboard) it is the
full set:

| Key | Does |
| :--- | :--- |
| `Vol` / `Shift + Vol` | Quieter / louder, in 5% steps, capped at 100% |
| `Fn + Vol` | Mute / unmute |
| `Fn + ,` / `Fn + .` | Screen dimmer / brighter |

All five keep working while the screen is locked - music does not stop being
too loud because swaylock is up, and a panel too dark to read is a panel you
cannot type the password into. A binding for a key your firmware never sends
costs nothing, so the brightness pair sits in the config either way.

Every menu entry is `<letter>. <label>`, and only the letter is read back: type
the letter or thumb down to the line, whichever your hand is already doing.
Nothing depends on where an entry sits in the list.

### The cheat sheet is generated, not written

`Alt + H` floats the whole key list over what you were doing (`q` closes it,
arrows scroll). It is not a document someone has to remember to update:
`~/.local/bin/uhelp` **parses `~/.config/sway/config`** and prints what is
actually bound there. Change a binding and the help changed with it - a cheat
sheet that can be wrong is one you stop trusting, and then it may as well not
exist.

Most bindings describe themselves (`kill`, `fullscreen toggle`). The cryptic
ones carry a `## label` line above them in the config:

```
## Take the window to the previous screen
bindsym $mod+Shift+Up move container to workspace prev; workspace prev
```

On its own line, because Sway has no end-of-line comments - everything after a
command is arguments to it, so `fullscreen toggle ## Fullscreen` is a config
error rather than an annotation. Section headings in the help are the config's
own `# --- NAME ---` banners.

**Not `Ctrl+H`**, which is the one Ctrl chord that cannot be taken: `Ctrl+H`
*is* backspace (`^H`). Sway grabs a bound key for good, so that binding would
cost backspace in every terminal program on the machine. `Alt + H` is one line
away in the config if you want it anyway.

### Sticky modifiers: no chord needs two hands

`Alt+Shift+Right` is three keys at once on a keyboard you are holding, which is
the one thing this system is supposed to not ask of you. So modifiers are
**one-shot**: tap `Alt`, tap `Shift`, tap `Right` - one finger, same result.
Holding them still works exactly as before, so nothing you already know breaks;
there is just a second way in.

This is [keyd](https://github.com/rvaiya/keyd), configured in
`system/etc/keyd/default.conf` and installed by the `system` stage. It remaps at
the evdev layer, below the compositor, so it applies in Sway, in a TTY and
inside every terminal program alike. It has to be there and not in the Sway
config: sticky keys are an X11 AccessX feature, and neither Sway nor xkbcommon
has an equivalent - an `xkb_options "misc:sticky_keys"` line looks right and
does nothing at all.

Right `Alt` is left alone on purpose: it is AltGr on the Polish layout, and an
armed AltGr would turn the next letter into a diacritic. An accidental tap
clears itself after 3 s, and `sudo systemctl stop keyd` puts the keyboard back
exactly as it was.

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

## Clipboard History

Wayland has no clipboard manager in the compositor. A selection lives in the
process that made it and dies with it: close the terminal you copied out of and
the paste is gone, with nothing to say it happened. Two packages fix that, and
both are plain apt lines in `packages.list`:

* **`wl-clipboard`** - `wl-copy` / `wl-paste`, the actual clipboard access.
* **`cliphist`** - a history behind it, in `~/.cache/cliphist/db`.

Copying does not change: it is still the terminal's own `Ctrl + Shift + C`, or
whatever the program you are in uses. What is new is everything you copied
*before* that:

* **`Alt + C`** -> the history as a Fuzzel list. Type to filter, Enter to put
  that entry back on the clipboard, then paste as usual.
* **`Ctrl + Space` -> `c`** -> the same picker, plus deleting one entry and
  wiping the lot.

Images are in there too - screenshots show up as
`[[ binary data 41 KiB png 1280x720 ]]` and come back as the image, byte for
byte.

**Why cliphist and not clipse.** cliphist has no UI of its own: it prints the
history as lines and takes a line back on stdin. That makes the picker Fuzzel -
the same launcher as `Alt + D` and every uCommander menu, themed once in
`.config/fuzzel/fuzzel.ini`. clipse is a full-screen Bubble Tea TUI, so it would
have brought a second theme file to keep in sync with that one, a second set of
navigation keys, and a floating-window rule, all for the same list. cliphist is
also in trixie, so it is an apt line that gets security updates rather than
another pinned download in the `tools` stage.

**How it records.** Sway starts a pair of watchers at login:

```
exec_always ~/.local/bin/uclip watch
```

Two, not one, because `wl-paste --watch` is per MIME family - a lone
`--type text` watcher records everything you copy in a terminal and silently
drops every screenshot. `exec_always` fires again on each config reload, so
`uclip watch` kills the previous pair first, the same way `ubar` does for
waybar; without that a few reloads leave you with six watchers writing the same
entry to the same database.

**Passwords.** cliphist skips anything carrying the
`x-kde-passwordManagerHint` mime type, which is what password managers set on a
copied secret. Nothing else is filtered - if something you did not want lands in
there, `Ctrl + Space` `c` `d` removes that one entry and `w` empties the
history.

## The Login Screen

`greetd` on tty1, running `tuigreet`. It is the first thing the machine shows
after the kernel stops talking, and the last thing running from it once you are
in - greetd stops the greeter the moment authentication succeeds and starts your
session in its place, so a logged-in Phalanx is paying for one small daemon
waiting on a socket, not a display manager parked in RAM for the whole session.

```
                                   21:47   Fri 07 Aug
┌─ Authenticate on phalanx ────────────────────────────────────────────────────────────┐
│                                                                                      │
│                                                                                      │
│  . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . .   │
│                                                                                      │
│  ########    ##      ##    ######    ##            ######    ##      ##  ##      ##  │
│  ##      ##  ##      ##  ##      ##  ##          ##      ##  ####    ##    ##  ##    │
│  ########    ##########  ##########  ##          ##########  ##  ##  ##      ##      │
│  ##          ##      ##  ##      ##  ##          ##      ##  ##    ####    ##  ##    │
│  ##          ##      ##  ##      ##  ##########  ##      ##  ##      ##  ##      ##  │
│                                                                                      │
│                         the opposable thumb driven cyberdeck                         │
│  . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . . .   │
│                                                                                      │
│                             Linux 7.1.4-v8+  ::  phalanx                             │
│                                                                                      │
│  Username: mac                                                                       │
│                                                                                      │
│  Password: ******                                                                    │
│                                                                                      │
│                                                                                      │
└──────────────────────────────────────────────────────────────────────────────────────┘
                           F2 command   F3 session   F4 power
```

**No compositor runs before you log in.** A graphical greeter means a second
Wayland session - compositor, terminal, wallpaper - started for a password box
and torn down again, on a machine whose entire userland is terminals. tuigreet
draws on the bare VT instead, which the kernel has already rotated for us
(`fbcon=rotate:1` in the base image's `cmdline.txt`, the console-side twin of
`output DSI-1 transform 90`), so the greeter arrives the moment systemd reaches
it and costs a few megabytes until it exits.

**The banner is `/etc/issue`**, which is also what `agetty` prints on tty2-tty6:
one file that says what this machine is, on every console it has. ASCII and
nothing else, deliberately - the console font is 256 glyphs of Terminus and has
no Private Use Area, so a Nerd Font logo there is a row of blank boxes, and
`█`-style block art is a gamble on which subset `console-setup` compiled. `#`
always renders. Every line is padded to the same 82 columns, because tuigreet
centres each line of the greeting independently and lines of differing width
would zigzag.

**It is in the right red.** The VT has sixteen colours and a hard-coded idea of
what they look like: its `red` is `#aa0000`. tuigreet themes by colour *name*
(it is a ratatui app on a 16-colour console; so is the starship prompt on
tty2), so rather than teach either of them a hex value they cannot use,
`/etc/vtrgb` redefines the palette itself to the sixteen colours in
`.config/foot/foot.ini`. After that the greeter, the boot messages and a shell
on `Ctrl+Alt+F2` are all drawn in the `#ff0055` that waybar, fuzzel, the tab
strip and the lock ring use. It is applied by `phalanx-vtrgb.service`, one
`setvtrgb` at boot, ordered before greetd.

### It remembers who you are

`--remember` and `--remember-user-session` keep the last successful username and
the session it started in `/var/cache/tuigreet`, so the daily case is: wake the
machine, see your name already in the field, type your password, Enter. The
installer creates that directory owned by `_greetd` (the greeter account
Debian's greetd package makes) - tuigreet writes as that user and forgets
everything silently if it cannot, which looks exactly like the flags not
working.

Enter on an *empty* username field opens a menu of the real accounts (uid ≥
1000) instead, which is the other half of not typing a username on a thumb
keyboard. Typing one still works, and is how you reach an account the filter
hides.

| Key | What |
| :--- | :--- |
| `F2` | Edit the command this login will run. |
| `F3` | Pick a session: **Phalanx OS** (this repo's Sway) or plain **Sway**. Remembered per user. |
| `F4` | Shutdown / reboot, without logging in first. |

`F4` and not tuigreet's default `F12`: the F-row on this keyboard is a `Fn`
chord, and F2/F3/F4 in a row is one thumb.

### What a login starts

`/usr/local/bin/phalanx-session`, which is also the `Exec=` of
`/usr/share/wayland-sessions/phalanx.desktop` - the entry `F3` offers. It sets
`PATH`, `XDG_CURRENT_DESKTOP`, `XDG_SESSION_TYPE` and `MOZ_ENABLE_WAYLAND`, then
runs Sway with its output in `~/.local/state/sway.log`.

It exists because **greetd does not run your login shell**. It execs
`/bin/sh -c 'exec <command>'` as you, with `/etc/profile` and `~/.profile`
sourced and nothing more, so `~/.zshenv` and `~/.zprofile` - where that
environment came from when tty1 autologged into zsh - are never read on this
path. The two files hold the same exports and have to be changed together.

Logging out (`Alt + Shift + E`, or `Ctrl + Space` → `p` → `e`) ends the session
and greetd puts the greeter straight back, which is also how you reach a second
account without rebooting.

### If it does not come up

The greeter has the panel, but nothing has the other VTs: `Ctrl + Alt + F2`
still gets a login prompt, and ssh still works. From either:

```bash
systemctl get-default                                   # graphical.target
readlink /etc/systemd/system/display-manager.service    # -> greetd.service
journalctl -u greetd -b                                 # a bad `command =` says so here
```

Those first two are the whole starting mechanism, and a boot that goes straight
into Sway with no password asked is one of them missing - `./install.sh system`
sets both and now says so if it could not.

To go back to booting straight into Sway, uncomment the `[initial_session]`
block at the bottom of it and put your username in: greetd runs that once per
boot and shows the greeter only after you log out. `sudo systemctl disable
greetd` plus re-enabling `getty@tty1` is the fuller retreat - `.zprofile` still
starts Sway on an autologged tty1, and that is why it is still there.

**Edit the copy in the repo, not the one in `/etc`.** Unlike the dotfiles,
system files are installed rather than symlinked, so `system/etc/greetd/config.toml`
is the source and the next `./install.sh` puts it back over anything changed in
place. The packaged original is kept once as `config.toml.bak-<timestamp>`, and
the same goes for `/etc/issue`.

## Idle, Dimming and the Lock Screen

**The CM5 cannot suspend.** BCM2712 has no S3, and the suspend-to-idle work in
the Raspberry Pi kernel targets the old BCM2835 boards - on a Pi 5 or CM5 there
is nothing to suspend to. Nothing in this repository calls `systemctl suspend`,
there is no Suspend entry in the Power menu, and that is not an oversight: it
would either refuse outright or hand you a device that needs the power button
held down to come back.

So idle here means **the panel**, which is where the current is anyway. On a 5"
DSI panel the backlight LEDs are the largest single draw the compositor can
switch off, and the display pipeline scanning out 1280x720 is the second.
Three stages, softest first, each undone by any key or a nudge of the
trackball:

| After | Stage | What |
| :--- | :--- | :--- |
| **1:30** | dim | Backlight to 10%. Nothing else - instant to undo, and it is the stage that does most of the saving. |
| **5:00** | blank | `output * power off`: backlight, DSI link and scanout all stop. |
| **10:00** | lock | swaylock. By now the screen has been dark for five minutes. |

**Blank before lock, deliberately.** Locking first is the stricter order and it
buys nothing here: from 5:00 the screen is already off, so there is nothing on
it to see. What the order does buy is picking the machine up after two minutes
and getting your session back instead of a password prompt on a thumb keyboard.

Stages and timeouts are in `.config/swayidle/config`, which is the file to
edit. It calls `~/.local/bin/uidle` rather than `brightnessctl` and `swaylock`
directly, because three of the four stages have a detail a one-liner gets
wrong:

* **Dim has to remember what it dimmed from**, and must never *brighten* the
  screen. `brightnessctl set 10%` is an absolute 10%, so if you are reading at
  5% in the dark, an idle "dim" would light the panel up. `uidle dim` resolves
  the percentage against the panel's own maximum, leaves anything already
  dimmer alone, and writes the previous value to `$XDG_RUNTIME_DIR` so
  `undim` restores what you actually had.
* **Lock must not stack.** The 10-minute timeout can land on a screen you
  locked by hand nine minutes ago, and a second swaylock is a password prompt
  you have to answer twice.
* **A lock that fails to start is the worst outcome available**: the other
  stages carry on, the screen goes dark, and the session is wide open to
  whoever presses a key. `uidle lock` checks swaylock's exit status and says so
  in `swaynag` rather than failing quietly.

### Staying awake

Reading a long page is exactly when nothing generates input, so
**`Ctrl + Space` -> `p` -> `i`** stops idle management until you switch it back
on. While it is off the bar grows an amber coffee cup - the only thing on the
system that explains a screen which never blanks - and clicking the cup hands
idle management back.

`Alt + L` locks now instead of in ten minutes. `loginctl lock-session` reaches
the same lock screen, so there is one of them however it was asked for.

### The password is your Unix password

The same password as the login screen, and past the lock screen there is no
other way in: tty1 belongs to greetd and the session on it, so there is no
second console to kill swaylock from. **An account with no password set cannot
unlock** - the way back in would be ssh or the power button, and on the login
screen it leaves you relying on Debian's PAM stack shipping `nullok`.
`./install.sh` checks for that and
tells you to run `sudo passwd`; if you would rather not have a lock screen at
all, delete the `timeout 600` line from `.config/swayidle/config`.

The lock screen is black with a `#ff0055` ring, and there is no
blurred-screenshot background: a blurred screenshot is the contents of your
session drawn on the lock screen, which is most of what locking it was for. The
ring is not drawn until you touch a key, either - a permanently lit indicator
is a lit region of panel on the one screen whose whole point is that nothing is
being lit.

## The Prompt

One line, because a two-line prompt costs a row of output per command and there
are 33 of them. `~/.config/starship.toml` lists the modules explicitly, which is
also the only performance tuning it needs: the forty-odd starship knows about
and this file does not name - every language runtime, cloud provider and package
manager - are never evaluated at all.

```
~/phalanx-os main *? 5s 130 >
 path        branch          |  |  |
                    changes -+  |  +- exit code, when it isn't 0
                       how long -+     ("130" is Ctrl+C, "127" a typo)
```

Markers are ASCII and colours are palette *names*, not hex. Both for the same
reason: zsh is the login shell on every TTY, not just inside foot, and the
console font has no Private Use Area - a Nerd Font glyph there is a blank box.
Naming the colours means they resolve through
`.config/foot/foot.ini`, where `red` is already the `#ff0055` used everywhere
else; retheme the terminal and the prompt follows.

Battery appears below 20%. The bar is not always there - `Alt + B` hides it, a
TTY never had one - and on a device you are holding that stops being a detail.

`.zshrc` keeps the old hand-written prompt as a fallback for when starship is
missing: the `dotfiles` stage can land before `packages` has succeeded, and a
shell that comes up bare because one binary is absent is a bad place to be on a
machine whose only other terminal is that one.

### Typing less

Two additions to `.zshrc`, both with the same fallback bargain as the prompt -
if the piece is missing you get plain zsh, never a broken key.

* **Ghost text.** `zsh-autosuggestions` greys in the most recent history line
  starting with what you have typed; `Right` or `End` accepts it, anything else
  carries on over the top. The strategy is deliberately `history` only - the
  `completion` strategy re-runs the completion system on every keystroke, which
  on this CPU you can feel. `SHARE_HISTORY` is what makes a command typed in
  one terminal show up as a suggestion in the next.
* **Tab is a picker.** `fzf-tab` pipes the completion candidates into `fzf`
  instead of drawing zsh's menu, so completing a path is the same motion as
  every other list on this machine: type to narrow, Enter to take. Debian
  packages `fzf` but not the plugin, so `install.sh tools` fetches it - pinned,
  same as yazi and helix.

Two settings in there are easy to undo by accident. `zstyle ':completion:*'
menu no` is what lets fzf-tab take the completion over; put `menu select` back
and you get the old menu with fzf-tab silently never firing, which looks
exactly like a failed install. And `zsh-autosuggestions` must be sourced
*after* fzf-tab, because both wrap zle widgets and the second one has to see
the first one's work.

## Status Bar

Waybar sits at the top of the screen: workspaces and the focused window on the
left, CPU / RAM / temperature / brightness / volume / Wi-Fi / battery / clock on
the right, and a `≡` button on the far left that opens uCommander.

Every module is built into waybar - no polling scripts - and every click lands
in the TUI that owns it: network → `wlctl` (`nmtui` if wlctl isn't installed),
volume → `pulsemixer` (right-click; left-click mutes), CPU and RAM → `btop`.
Scrolling over the brightness or volume module changes it. Hovering a module
gives you the word back as a tooltip.

**Brightness, volume and Wi-Fi show a glyph and no number.** A percentage you
are not currently changing is a number nobody reads, and three of them in a row
was most of the right-hand group spent on digits that do not move. Volume and
Wi-Fi keep the *level* in the shape of the glyph instead - the icon walks up
its family (`volume-low` → `-medium` → `-high`, `wifi-strength-1` → `-4`) as the
value climbs, because "is the signal weak" is a question you answer by
glancing and "is it 47 or 52" is not. Brightness gets no such family: you can
see how bright the screen is by looking at the screen. The figures are all
still one hover away.

Labels are Nerd Font glyphs at **18px in a 32px bar**. The panel is ~290 DPI,
where the old 12px was about a millimetre of cap height - fine on a monitor,
not on something you hold. The icons pay for half of that increase and the
screen pays for the rest: measured at real advance widths, the right-hand group
was 470px with words at 12px and would be 690px with words at 18px; with
glyphs it came back to 582px, and dropping the three percentages above took
another bite out of that. Every codepoint was checked against the pinned
JetBrainsMono Nerd Font release, so if you run `install.sh` without its `tools`
stage, this is the thing that turns into boxes.

The `SDR` / `LoRa` indicators stay **words**. Which radio is powered up is the
one reading on this bar you should not have to infer from a picture.

The only exception is the pair of AIO v2 radio indicators, and they earn it: a
powered rail is current drawn and, for LoRa, a radio transmitting. They appear
only while that is true, and only on a machine that has the board.

The **amber coffee cup** works the same way and for the same reason: it is
there only while auto-dim has been switched off, because a screen that never
blanks is a battery draining for a reason nothing else on the machine would
explain. Clicking it hands idle management back. Amber rather than the accent,
so it does not read as one more radio being live.

32 px is a lot on a 720 px-tall panel, so `Alt + B` sends waybar `SIGUSR1` and it
disappears until you ask for it back. Sway starts it through
`~/.local/bin/ubar`, which replaces any running instance - reloading the config
never leaves you with two bars - and logs to `~/.local/state/waybar.log`.

Colours live in `dotfiles/.config/waybar/style.css`: black, white, and the same
`#ff0055` fuzzel and the zsh prompt use.

## Notifications

Until mako there was no notification daemon at all, which is worth stating
plainly: nothing owned `org.freedesktop.Notifications`, so every `notify-send`
on the system - from a script, a package, anything - was accepted by the bus
and dropped. Not "no notifications appeared". *Discarded.*

**Nothing starts mako.** The package ships a D-Bus service file, so the bus
starts it the first time something notifies and not one moment before. There is
no `exec mako` in the Sway config on purpose: a machine that never notifies
pays nothing for it, and an `exec_always` would also collide with itself on
every config reload, the second instance failing to take the bus name. This is
the same bargain greetd makes - the thing is there when it is needed and absent
when it is not.

| Key | Does |
| :--- | :--- |
| `Alt + N` | Dismiss the newest notification |
| `Alt + Shift + N` | Dismiss all of them |

Normal notifications clear themselves after 5 s, low-urgency ones after 2.5 s,
and **critical ones never do** - they wait for `Alt + N`, because the point of a
critical notification is the one you were not looking at when it arrived.

That expiry rule is what the repo's own scripts are built on. `urf` and `uclip`
both used to open a floating terminal with an `[Enter]` prompt to say anything
at all, for want of anywhere else to put a message; both now send a
notification, and both send errors at **critical** urgency. Not for drama - for
the timeout. These are the messages that name a command you have to type
(`sudo apt install cliphist`, `./install.sh aio`), and one that vanished while
you were still reading it is barely better than no message. Informational lines
go out at normal urgency and take the usual five seconds.

The terminal is still there as the fallback, and it earns its keep: the
`dotfiles` stage can land before `packages` has installed `libnotify-bin`, and
over SSH there is no session to notify. The code path that explains missing
things is the last one that should itself go quiet.

Styling is `dotfiles/.config/mako/config`: the same black / white / `#ff0055`
and the same 2 px border as a Sway window, so a notification reads as one more
window rather than a different kind of object. `makoctl reload` applies an edit
without restarting anything.

Two decisions in that file are load-bearing and both look like things worth
"fixing" later:

* **`layer=top`, not `overlay`.** swaylock is on the overlay layer, and mako
  staying underneath is what keeps notification text off a locked screen. Move
  it up and the lock screen starts leaking the contents of your messages to
  anyone holding the device.
* **No margin arithmetic for the bar.** mako claims no exclusive zone, so the
  compositor already places it inside the area waybar reserved. The 32 px is
  not something this file should know about.

`dbus-user-session` is in `packages.list` for this and nothing else: D-Bus
activation needs a user bus to activate on, and the lite base image does not
necessarily have one. Without it mako is a daemon nothing ever starts, which
from the outside is indistinguishable from mako being broken.

## Portals, and why an application needs them

`xdg-desktop-portal` is what an application talks to when it wants something
outside its own window: a file dialog, your screen, a URI opened. It is a
router, not an implementation, and the three packages are three jobs - the
router, `-wlr` for screenshot and screencast on a wlroots compositor, `-gtk`
for the file chooser itself.

**Which backend answers which request is not shipped by any of them.** Both
backends advertise what they *can* do and leave the router to work it out,
which it does inconsistently and silently. `.config/xdg-desktop-portal/sway-portals.conf`
writes it down: screenshot and screencast to `wlr`, everything else to `gtk`.
Hand screencast to the GTK backend instead and screen sharing is offered,
accepted, and then produces nothing at all.

That file is named for `XDG_CURRENT_DESKTOP`, which `phalanx-session` and
`.zprofile` both export as `sway`. The other half is `WAYLAND_DISPLAY` reaching
the D-Bus activation environment - `xdg-desktop-portal-wlr` is started by
systemd, which does not otherwise know a compositor exists. Debian's sway
package handles that in `/etc/sway/config.d/50-systemd-user.conf`, which is why
the Sway config ends with `include /etc/sway/config.d/*`. Delete that line and
screen sharing breaks for reasons that lead nowhere near it.

## Screenshots

`Alt + P` takes one, `Alt + Shift + P` after dragging a rectangle. Both go to
`~/Pictures/Screenshots/` **and** the clipboard in the same motion - the
clipboard is what you want nine times out of ten, and the file is what you want
the tenth, an hour later, when it turns out you did need it.

There is no `Print` binding. Unlike the media keys, which this keyboard
demonstrably sends, no uConsole firmware layer is known to carry a Print key -
and an unused binding is not free here, because `uhelp` prints every `bindsym`
and it would put two dead rows in the cheat sheet next to the two that work. If
your firmware does map one, it is a line:

```
bindsym Print exec ~/.local/bin/ushot
```

Escaping out of the region select leaves no file and says nothing, which is the
same as never having pressed the key. A missing `grim` says so, once, and does
not expire.

## HackerGadgets AIO v2

The [AIO v2](https://hackergadgets.com/) board puts an RTL-SDR, a LoRa SX1262,
a GPS, an RTC and a USB hub inside the uConsole, each on its own **GPIO power
rail**. Nothing is powered until you ask for it, which is the only sane
arrangement on a device running off two 18650s - and it means "open the SDR"
has to mean "switch GPIO 7, wait for the dongle to enumerate, *then* start the
receiver". That sequence is what `~/.local/bin/urf` exists for.

It is an add-on kit, so it is the one stage you have to **ask for once**:

```bash
./install.sh aio       # only with the board fitted
sudo reboot            # the SPI/UART/RTC overlays need one
```

After that it is part of the machine, and a plain `./install.sh` keeps it
updated along with everything else - the installer notices `aiov2_ctl`, its
checkout or the `phalanx-aio.txt` include and adds the stage back in. On a
uConsole without the board, none of those exist and it stays out.

| | |
| :--- | :--- |
| `aiov2_ctl` | [upstream](https://github.com/hackergadgets/aiov2_ctl), cloned to `~/.local/src/aiov2_ctl`. Drives the rails via `pinctrl`. Its own `aiov2_ctl --update` keeps working. |
| `meshtasticd` | The daemon that owns the SX1262, from [Meshtastic's Debian beta repo](https://meshtastic.org/docs/meshtasticd/installation/debian). This stage also drops the AIO v2 pin map into `/etc/meshtasticd/config.d/` and keeps the service **off at boot** - `urf mesh` powers GPIO16 and starts it, and stops it when the client closes. A sudoers rule scoped to this one unit lets aiov2_ctl do that from a keybinding (`sudo -n` never prompts). |
| `rtl-sdr` | `rtl_fm` and friends, plus the udev rules and the DVB-driver blacklist that keep the dongle usable. |
| `sdrpp` | **SDR++ Brown** ([sannysanoff's fork](https://github.com/sannysanoff/SDRPlusPlus)), from its `sdrpp_debian_trixie_aarch64.deb` - a build for this exact Debian release, so nothing is compiled on the CM5. |
| `termtastic` | The default Meshtastic client - chat, nodes, telemetry and device config ([termtastic.app](https://termtastic.app)). Installed by the `tools` stage, on every machine; the Radio menu here opens it against `meshtasticd` over `127.0.0.1:4403`, or a node on a serial port. |
| `readsb` | The ADS-B decoder, from Debian. Its packaged service is **disabled on purpose** - see below. |
| `gpsd` | pointed at `/dev/ttyAMA0` (CM5) or `/dev/ttyS0` (CM4), whichever this machine has. |
| `phalanx-aio.txt` | SPI1, the UART and the PCF85063A RTC, included from `config.txt`. Per-module, from HackerGadgets' own setup guide. |

**`Ctrl+Space` → `Radio`, or `$mod+R`:**

| | |
| :--- | :--- |
| `s` | **SDR listen** - pick a band, and the rail powers down again when you close the window |
| `w` | **SDR++ waterfall** - the same rail dance, then SDR++ Brown. Offered only when it is installed |
| `a` | **ADS-B aircraft** - `readsb --interactive`, a live table of what is overhead. Rail off when you close it |
| `l` | **LoRa mesh** - `termtastic` on the saved node; the LoRa rail is powered on to start it and off again when the client closes |
| `g` | **GPS monitor** - `gpsmon`, also left running, because a cold fix costs minutes |
| `r` | **Rails** - every rail with its current state, one tap to flip it |
| `c` | **Mesh node** - change what `termtastic` connects to; only needed when the node changes |
| `i` | **Status** - `aiov2_ctl --status`, including what the board is drawing |

The bar grows an `SDR` / `LoRa` indicator **only while that rail is live** -
they are the one thing on it that says something is *happening* rather than
what a number is, and clicking one switches it off. On a uConsole without the
board they never appear at all: `urf` prints nothing when `aiov2_ctl` is
missing, waybar hides a custom module with empty output, and the `Radio` entry
is added to uCommander only when the tool is there. The dotfiles are the same
either way.

### The one GUI

SDR++ Brown is the only graphical program Phalanx installs, and the exception
earns itself: a waterfall is the thing a terminal genuinely cannot draw. It
gets the same rail discipline as everything else here - `urf sdrpp` powers
GPIO 7, waits for the dongle to enumerate, runs SDR++, and switches the rail
back off when the window closes. Only if *this* run switched it on: the rail is
shared, and someone may be listening from another window.

It is installed by this repo rather than by `sudo aiov2_ctl --add-apps`, which
is what HackerGadgets suggest. That command pulls their whole GUI bundle
(`meshtastic-mui`, `sdrpp-brown`, `tar1090`, `pygpsclient`) in a single `apt`
call, aborts the lot if any one of them fails, and is not something this repo
can pin, verify or repair when it goes wrong.

**If you already ran it, theirs wins.** `sdrpp-brown` is the same program under
a different package name, and two packages putting a binary at the same path is
a dpkg file conflict rather than a second copy - so the installer checks for it
and leaves it alone. The `Radio` menu looks for the binary, not the package, so
the entry works either way.

**There is no version pin, and that is upstream's shape rather than an
oversight.** The release tag is `stable` and its assets are replaced in place,
so there is no version string to compare against without downloading first. The
installer therefore skips it when it is installed at all, and the update is
explicit:

```bash
./install.sh --force aio
```

Its declared dependencies are five `-dev` packages and the payload carries the
IT++ headers as well - some megabytes of headers this machine will never
compile against. That is upstream's packaging; the alternative is building
SDR++ on a CM5, which is not a trade worth making.

### ADS-B, and why not tar1090

`aiov2_ctl --add-apps` installs `tar1090`, and on a fresh machine that is what
breaks the whole command: `apt` runs all four of their packages in one call, so
when tar1090's postinst fails it takes `meshtastic-mui` and `pygpsclient` down
with it.

It fails for a reason no amount of reinstalling fixes. **tar1090 is a web UI,
not a decoder.** It draws aircraft from an `aircraft.json` that something else
has to produce, and with nothing producing one it says exactly that:

```
could not find aircraft.json in any usual places!
```

`./install.sh aio` recognises the half-configured package that leaves behind
(the status dpkg reports as `iF`) and removes it before its own apt calls, so a
failed `--add-apps` does not have to be repaired by hand first. Nothing else on
the machine depends on tar1090.

The usual answer is to run a decoder as a service - and on this machine that
answer is wrong twice over. A decoder starting at boot finds no dongle, because
GPIO 7 is off and the RTL-SDR is not powered until something asks for it, so it
would restart-loop for the whole uptime of the device. And serving a map to a
browser means putting a browser on a machine whose entire premise is that a
terminal is enough.

So Phalanx uses **`readsb --interactive`**: the same decoder, drawing its own
aircraft table in ncurses. No webserver, no JSON, no browser, one package from
Debian. `./install.sh aio` installs it and **disables its service**, and
`urf adsb` is what runs it - power the rail, wait for the dongle, run the
decoder, power the rail back down when you close the window.

If you want the map after all, readsb can feed it: `--write-json <dir>` is the
flag tar1090 is waiting for. That needs a browser, and LibreWolf (the `browser`
install stage) is there for it - but it is an escape hatch for pages like this,
not the default way to use the machine. The terminal remains the premise; the
browser is what you reach for when a page genuinely cannot fit in one.

### The mesh node is chosen once

`termtastic` has no command-line arguments: its connection lives in
`~/.config/termtastic/app.ron`, read once at startup, and it connects to the
*active* device on its own. So the node has to be decided before the client is
opened, which is what a menu entry exists to do - `urf mesh` works it out once
and writes it to `~/.config/phalanx/mesh.conf`, then translates that into
termtastic's config on every launch.

It looks for two kinds of node: anything under `/dev/serial/by-id/` (the stable
name, not `ttyACM0` - it survives a reboot and says what the device is), and
`meshtasticd` on this machine driving the AIO v2's SX1262. One candidate is used
without asking; several get a one-time picker; the answer is saved either way.
That file is **generated, not shipped** - which node you talk to is a property
of this machine and what is plugged into it. Edit it, delete it, or use
`Radio > Mesh node` to be asked again.

Only the on-board radio gets the LoRa rail switched on and `meshtasticd` waited
for - and it is switched **off again when the client closes**. The node lives
only while you are in the client; leave the rail powered from
`Radio > Rails > LoRa` if you want it to stay in the mesh after you quit. A node
on a serial port has its own power supply and gets no rail treatment at all.

**meshtasticd is what owns the radio.** The AIO v2's SX1262 is wired to SPI1,
not to a USB serial port, so there is no `/dev/ttyACM` for a client to open.
The daemon is installed by `./install.sh aio` from Meshtastic's Debian beta
repo, together with the pin map in `/etc/meshtasticd/config.d/aio-v2-lora.yaml`
(SX1262, `spidev1.0`, IRQ 26 / Busy 24 / Reset 25), and it is kept **off at
boot**: the rail is off then, and a daemon that starts before it is powered
fails five times in ten seconds and then sits on systemd's `start-limit-hit`
for the rest of the boot. `urf mesh` powers GPIO16 first and aiov2_ctl starts
the service; `urf` stops it again when the client closes.

termtastic supports serial and BLE as well - for USB Meshtastic radios and
phones - it is only the on-board SX1262 that has no serial port of its own. A
region has to be set once before the radio will transmit: termtastic's Settings
screen does it, or the Meshtastic CLI if you have it installed
(`meshtastic --set lora.region EU_868`).

When `urf mesh` says there is nothing to talk to, `./tools/diag-mesh.sh` prints
everything that decision is made from - which `urf` is on PATH and how old its
checkout is, where `meshtasticd` is installed, whether its unit is enabled,
whether the config has a radio defined, the state of the LoRa rail, any serial
nodes, and the saved choice. It is read-only and needs no sudo; the report is
also written to `/tmp/phalanx-mesh-diag.txt` so it can be copied off the device.

When the message is the other one - `meshtasticd is not answering on
127.0.0.1:4403` - `./tools/diag-meshtasticd.sh` is the focused version: SPI1
(`/dev/spidev1.0`), the AIO v2 radio profile, `sudo -n` (which is how aiov2_ctl
starts the unit), `start-limit-hit`, the daemon's journal and the LoRa rail. It
ends with a verdict naming the one that is wrong.

## Repository Layout

```
install.sh        installer and updater - no arguments does everything
tools/            prepare-image.sh (host: fixes the base image)
                  diag-mesh.sh (device: read-only mesh/Radio diagnostic)
                  diag-meshtasticd.sh (device: focused 4403/meshtasticd diagnostic)
packages.list     plain apt names, # comments allowed
dotfiles/         mirrors $HOME, symlinked file by file
  .zshenv .zshrc .zprofile
  .config/sway/config
  .config/waybar/config.jsonc  style.css
  .config/fuzzel/fuzzel.ini
  .config/foot/foot.ini
  .config/mako/config          notification style and timeouts
  .config/xdg-desktop-portal/sway-portals.conf   which backend answers what
  .config/swayidle/config      dim / blank / lock timeouts
  .config/swaylock/config      the lock screen
  .config/starship.toml
  .local/bin/ucommander  ubar  uclip  uidle  urf  uhelp  udoctor  ushot
system/           files that need root, installed (not linked)
  boot/firmware/phalanx.txt       always
  boot/firmware/phalanx-aio.txt   only ./install.sh aio
  etc/keyd/default.conf           sticky modifiers
  etc/meshtasticd/config.d/aio-v2-lora.yaml   SX1262 pin map for the AIO v2
  etc/sudoers.d/phalanx-meshtasticd.in        NOPASSWD for that unit only
  etc/greetd/config.toml          the login screen: greeter, flags, theme
  etc/issue                       its banner, and every getty's
  etc/vtrgb                       the console's sixteen colours
  etc/systemd/system/greetd.service.d/phalanx.conf     greetd owns tty1
  etc/systemd/system/phalanx-vtrgb.service             loads etc/vtrgb
  etc/systemd/system/getty@tty1.service.d/autologin.conf.in   no-greetd fallback
  usr/local/bin/phalanx-session   what a successful login runs
  usr/share/wayland-sessions/phalanx.desktop           and its F3 menu entry
```

The scripts in `~/.local/bin` each exist because more than one thing needs to
agree about something:

* **`ucommander`** - the menus. Also takes a submenu name (`ucommander radio`),
  which is what `Alt+R` runs.
* **`ubar`** - starts waybar, replacing any instance already running, so a
  config reload never leaves you with two bars.
* **`uclip`** - the clipboard history: the watchers Sway starts at login
  (`uclip watch`) and the Fuzzel picker behind `Alt+C`, so the binding, the
  watcher and the menu cannot disagree about which of them owns the history.
* **`uidle`** - what `.config/swayidle/config` calls at each stage, plus the
  swayidle process itself. Dimming has to remember what it dimmed from, and
  every route to the lock screen - the timeout, `Alt+L`, the menu, logind -
  has to land on one swaylock rather than stack a second.
* **`urf`** - the AIO v2 rails and the radios behind them. The bar, the menus
  and the keybinding all go through it, so `SDR on` means one thing and there
  is one file to fix when it doesn't. `urf doctor` explains why the bar is not
  showing the radio modules.
* **`uhelp`** - the cheat sheet, read out of the Sway config so it cannot drift
  from it.
* **`ushot`** - screenshots, to `~/Pictures/Screenshots` **and** the clipboard
  at the same time. The clipboard is what you want nine times out of ten; the
  file is what you want the tenth, an hour later. Pressing Escape out of the
  region select leaves no file and says nothing, the same as never having
  pressed the key.
* **`udoctor`** - whether this machine is ready to have *applications* put on
  it, which is a different question from whether the session works. Everything
  it checks fails silently: a missing portal means a degraded file dialog and
  no screen sharing, with no error anywhere; a wrong clock means `apt` and TLS
  failing in a way that reads like a broken network. Exit 1 if something an
  application depends on is missing, so `udoctor --quiet` fits in a hook.

  ```bash
  udoctor              # the full report
  udoctor --quiet      # only what is wrong
  ```

  Every probe is guarded: run it on a machine that is not a uConsole - the one
  this repo is written on - and it reports what it could not check and exits 2,
  rather than claiming a clean bill of health it did not earn.

### Customizing

* **Screen upside down** -> `output DSI-1 transform 90` in the Sway config; 270
  is the other possibility. Both DSI connectors are listed, because which one
  the panel lands on depends on the compute module.
* **Text too small / too large** -> `pixelsize` in
  `.config/foot/foot.ini` and `.config/fuzzel/fuzzel.ini`. Pixels, not points,
  and deliberately: this panel is ~290 DPI, and a point size sent through that
  either fills the screen with 30 columns or shrinks to something unreadable.
* **Clipboard history off / bigger / smaller** -> the `exec_always
  ~/.local/bin/uclip watch` line in the Sway config stops it being recorded at
  all; `--width` / `--lines` in `~/.local/bin/uclip` size the picker, and
  `-preview-width` next to them should match the width or entries get cut off.
* **Screen dims / blanks / locks too soon or too late** -> the three `timeout`
  lines in `.config/swayidle/config`, in seconds. Deleting one drops that
  stage; deleting `timeout 600` means it never locks. `DIM_PERCENT` at the top
  of `~/.local/bin/uidle` is how dark the dim goes.
* **Sticky keys in the way** -> `system/etc/keyd/default.conf`, then
  `./install.sh`. `sudo systemctl stop keyd` disables them outright.
* **The login banner** -> `system/etc/issue`, then `./install.sh`. Keep every
  line the same width (82 now) or the centring zigzags, and keep it ASCII - the
  console font has nothing else. `--width` in `system/etc/greetd/config.toml`
  has to stay wider than the art, or tuigreet wraps it.
* **Login screen colours** -> the `--theme` line in
  `system/etc/greetd/config.toml`. Colour *names* only; what those names look
  like is `system/etc/vtrgb`, which is `.config/foot/foot.ini`'s palette in
  `setvtrgb` form (three lines: red, green, blue, sixteen values each).
* **Boot straight into Sway again** -> the `[initial_session]` block at the
  bottom of `system/etc/greetd/config.toml`, then `./install.sh`.
* **Packages** -> add a line to `packages.list`, re-run `./install.sh`.
* **Browser** -> the `browser` stage installs LibreWolf from its own apt repo
  (via `extrepo`, so `apt upgrade` keeps it updated). Remove it with
  `sudo extrepo disable librewolf && sudo apt purge librewolf`. Its `.desktop`
  already shows up in fuzzel (Ctrl+Space); there is no menu entry to add.
* **Dotfiles** -> edit them in `$HOME` (you're editing the clone) and commit.
  Edits to a file that is already linked are live as soon as you save; new
  files need one `./install.sh` to get linked.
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
