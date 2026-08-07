#!/usr/bin/env bash
#
# Phalanx OS installer.
#
# Runs on a device that already boots ak-rex's ClockworkPi Debian 13 image:
# https://images.ak-rex.com/ - that image carries the patched kernel, the
# uConsole device-tree overlays and the audio quirks. This script only layers
# our userland on top: packages, the three tools Debian does not package, the
# dotfiles (symlinked straight out of this clone) and a handful of system bits.
#
# Run it as your normal user - it calls sudo where it needs to.
# Safe to re-run: every step checks before it acts.
#
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Not in Debian trixie - pulled from upstream releases. Bump here.
YAZI_VERSION="${YAZI_VERSION:-26.5.6}"
HELIX_VERSION="${HELIX_VERSION:-25.07.1}"
NERD_FONTS_VERSION="${NERD_FONTS_VERSION:-v3.5.0}"
WLCTL_VERSION="${WLCTL_VERSION:-v0.1.9}"
# AIO v2 only (the `aio` stage).
MESHTUI_VERSION="${MESHTUI_VERSION:-0.13.0}"
AIOV2_CTL_REF="${AIOV2_CTL_REF:-main}"

FORCE=0
BACKUP_SUFFIX="bak-$(date +%Y%m%d-%H%M%S)"

log()  { printf '\n\033[1;31m>>>\033[0m %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '    \033[1;33m!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m!!!\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: ./install.sh [options] [stage ...]

With no arguments it does everything, in the order below, skipping whatever is
already in place - so it is both the installer and the updater. There is no
separate command for "just the dotfiles" or "just the radio board":

  git pull && ./install.sh

Stages:
  packages   apt packages from packages.list
  tools      yazi, helix, wlctl, JetBrainsMono Nerd Font (upstream releases)
  dotfiles   symlink dotfiles/ into \$HOME
  system     autologin, boot config, keyd, services, shell, groups
  aio        HackerGadgets AIO v2 - aiov2_ctl, rtl-sdr, meshtui, gpsd, the
             SPI/UART/RTC overlays

The aio stage is the one exception to "no arguments does everything", and only
in one direction: a default run includes it on a machine where it has already
been installed, and never on one where it has not. It switches GPIO rails,
takes over the UART and disables the CM5's own RTC - reasonable on every update
of a machine with the board, never reasonable on one without. Fit the board,
then run it by name once:

  ./install.sh aio

Naming any stage runs exactly those, in the order you name them.

Options:
  --force    redo the upstream tools even if the pinned version is there
  -h|--help  this text
EOF
}

# --------------------------------------------------------------------------
# Has the AIO v2 stage ever run on this machine?
#
# Three markers, because the answer has to survive the ways a machine gets into
# this state: aiov2_ctl on PATH is the stage having completed, the checkout is
# it having got most of the way, and the config.txt include is a board that was
# set up before this check existed. Any one of them means the board is this
# machine's business and an update should carry it along; none of them means
# leaving a plain uConsole alone, which is the whole point of asking.
aio_present() {
    command -v aiov2_ctl >/dev/null 2>&1 && return 0
    [ -d "$HOME/.local/src/aiov2_ctl/.git" ] && return 0
    grep -qs '^include phalanx-aio.txt' /boot/firmware/config.txt && return 0
    return 1
}

# --------------------------------------------------------------------------
# Packages
# --------------------------------------------------------------------------
# apt already skips what is installed, but it takes an `apt-get update` and a
# dependency solve to work that out - half a minute of network on a machine
# where the answer is almost always "nothing". So the diff is done here first,
# against dpkg's own list, and apt is only troubled when something is actually
# missing. One dpkg-query for the whole system rather than one per package: the
# list is ~40 names and this runs on a CM5.
#
# A virtual package (one satisfied by a provider under a different name) would
# never appear in dpkg's list and so would be "missing" on every run. Nothing in
# packages.list is virtual today; the cost if one ever is would be a needless
# apt call, not a wrong result.
stage_packages() {
    log "Packages"
    mapfile -t PKGS < <(grep -vE '^\s*(#|$)' "$REPO_DIR/packages.list")

    # Set difference, wanted minus installed. `comm -23` rather than a lookup
    # loop because both sides are already lists and this is one pipeline with
    # nothing to get wrong - and dpkg is asked once for the whole system rather
    # than once per name, which on a CM5 is the difference that matters.
    #
    # The status field has to be matched, not just the presence of a row:
    # dpkg-query lists packages that were removed but kept their config files
    # as `deinstall ok config-files`, and those are not installed.
    local missing=()
    mapfile -t missing < <(
        comm -23 \
            <(printf '%s\n' "${PKGS[@]}" | sort -u) \
            <(dpkg-query -W -f='${Package}\t${Status}\n' 2>/dev/null |
                  awk -F'\t' '$2 ~ /^install ok installed/ {print $1}' | sort -u)
    )

    if [ ${#missing[@]} -eq 0 ]; then
        info "all ${#PKGS[@]} packages already installed"
        return 0
    fi

    info "${#missing[@]} of ${#PKGS[@]} missing: ${missing[*]}"
    sudo apt-get update -qq
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${missing[@]}"
}

# --------------------------------------------------------------------------
# Upstream tools (not packaged in Debian trixie)
# --------------------------------------------------------------------------
stage_tools() {
    log "Upstream tools"

    # The upstream yazi .deb declares ffmpeg, imagemagick, ghostscript & friends
    # as hard Depends (~500 MB of preview machinery). The plain binary archive
    # plus the light helpers in packages.list gets us the same thing, lean.
    if [ "$FORCE" = 1 ] || ! yazi --version 2>/dev/null | grep -q "$YAZI_VERSION"; then
        info "yazi $YAZI_VERSION"
        local tmp; tmp="$(mktemp -d)"
        curl -fL --retry 3 --progress-bar -o "$tmp/yazi.zip" \
            "https://github.com/sxyazi/yazi/releases/download/v${YAZI_VERSION}/yazi-aarch64-unknown-linux-gnu.zip"
        unzip -q "$tmp/yazi.zip" -d "$tmp"
        sudo install -m 0755 "$tmp"/yazi-*/yazi "$tmp"/yazi-*/ya /usr/local/bin/
        rm -rf "$tmp"
    else
        info "yazi $YAZI_VERSION already installed"
    fi
    # Debian ships fd as `fdfind`; yazi (and muscle memory) look for `fd`.
    [ -x /usr/bin/fdfind ] && [ ! -e /usr/local/bin/fd ] && sudo ln -sf /usr/bin/fdfind /usr/local/bin/fd

    if [ "$FORCE" = 1 ] || [ "$(cat /opt/helix/.phalanx-version 2>/dev/null)" != "$HELIX_VERSION" ]; then
        info "helix $HELIX_VERSION"
        local tmp; tmp="$(mktemp -d)"
        curl -fL --retry 3 --progress-bar -o "$tmp/helix.tar.xz" \
            "https://github.com/helix-editor/helix/releases/download/${HELIX_VERSION}/helix-${HELIX_VERSION}-aarch64-linux.tar.xz"
        sudo rm -rf /opt/helix
        sudo mkdir -p /opt/helix
        sudo tar -xf "$tmp/helix.tar.xz" -C /opt/helix --strip-components=1
        sudo ln -sf /opt/helix/hx /usr/local/bin/hx
        echo "$HELIX_VERSION" | sudo tee /opt/helix/.phalanx-version >/dev/null
        # `hx` resolves its runtime next to the real binary, but be explicit.
        echo 'export HELIX_RUNTIME=/opt/helix/runtime' | sudo tee /etc/profile.d/helix.sh >/dev/null
        rm -rf "$tmp"
    else
        info "helix $HELIX_VERSION already installed"
    fi

    # nmtui covers Wi-Fi, but it is a modal wizard: four screens and a lot of
    # tabbing to switch network. wlctl is one list you arrow down. Both stay -
    # nmtui ships with NetworkManager and still works when this doesn't.
    local wlctl_url="https://github.com/aashish-thapa/wlctl/releases/download/${WLCTL_VERSION}/wlctl-aarch64-unknown-linux-musl"
    local want have
    want="$(curl -fsSL --retry 3 "$wlctl_url.sha256" 2>/dev/null | awk '{print $1}')"
    have="$(sha256sum /usr/local/bin/wlctl 2>/dev/null | awk '{print $1}')"
    if [ -z "$want" ]; then
        warn "wlctl $WLCTL_VERSION: could not fetch the checksum - skipping"
    elif [ "$FORCE" = 1 ] || [ "$want" != "$have" ]; then
        info "wlctl $WLCTL_VERSION"
        local tmp; tmp="$(mktemp -d)"
        curl -fL --retry 3 --progress-bar -o "$tmp/wlctl" "$wlctl_url"
        # Upstream publishes the hash next to the binary; the version is
        # pinned above, so checking it is free and it is the only download
        # here we can verify at all.
        if [ "$(sha256sum "$tmp/wlctl" | awk '{print $1}')" = "$want" ]; then
            sudo install -m 0755 "$tmp/wlctl" /usr/local/bin/wlctl
        else
            warn "wlctl $WLCTL_VERSION: checksum mismatch - not installed"
        fi
        rm -rf "$tmp"
    else
        info "wlctl $WLCTL_VERSION already installed"
    fi

    # Debian only ships the un-patched fonts-jetbrains-mono; waybar and the
    # ucommander menus want the Nerd Font glyphs.
    local font_dir=/usr/local/share/fonts/JetBrainsMonoNerdFont
    if [ "$FORCE" = 1 ] || [ "$(cat $font_dir/.phalanx-version 2>/dev/null)" != "$NERD_FONTS_VERSION" ]; then
        info "JetBrainsMono Nerd Font $NERD_FONTS_VERSION"
        local tmp; tmp="$(mktemp -d)"
        curl -fL --retry 3 --progress-bar -o "$tmp/JetBrainsMono.tar.xz" \
            "https://github.com/ryanoasis/nerd-fonts/releases/download/${NERD_FONTS_VERSION}/JetBrainsMono.tar.xz"
        sudo rm -rf "$font_dir"
        sudo mkdir -p "$font_dir"
        sudo tar -xf "$tmp/JetBrainsMono.tar.xz" -C "$font_dir"
        echo "$NERD_FONTS_VERSION" | sudo tee "$font_dir/.phalanx-version" >/dev/null
        sudo fc-cache -f >/dev/null
        rm -rf "$tmp"
    else
        info "JetBrainsMono Nerd Font $NERD_FONTS_VERSION already installed"
    fi
}

# --------------------------------------------------------------------------
# Dotfiles
# --------------------------------------------------------------------------
# Symlinked file by file rather than directory by directory: linking all of
# ~/.config would hand every other program's config to this repo, and per-file
# links leave anything we don't ship (foot, yazi themes, ...) alone.
stage_dotfiles() {
    log "Linking dotfiles into $HOME"
    local src rel dst linked=0 already=0 pruned=0
    while IFS= read -r -d '' src; do
        rel="${src#"$REPO_DIR"/dotfiles/}"
        dst="$HOME/$rel"

        if [ -L "$dst" ] && [ "$(readlink -f "$dst")" = "$src" ]; then
            already=$((already + 1))
            continue
        fi
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            mv "$dst" "$dst.$BACKUP_SUFFIX"
            warn "existing $rel moved to $rel.$BACKUP_SUFFIX"
        fi
        mkdir -p "$(dirname "$dst")"
        ln -s "$src" "$dst"
        info "$rel"
        linked=$((linked + 1))
    done < <(find "$REPO_DIR/dotfiles" -type f -print0)

    # A file deleted from the repo leaves its symlink behind in $HOME, pointing
    # at nothing. Harmless for a config nobody reads any more, not harmless for
    # ~/.local/bin/something: a dangling link there is a command that exists as
    # far as the shell's PATH lookup is concerned and fails as far as everything
    # else is. On an updating installer that is now a normal thing to happen, so
    # it gets cleaned up rather than left for whoever hits it.
    #
    # Only ever links *into this clone's dotfiles/* and only ever broken ones.
    # The directories to look in come from the repo tree rather than a walk of
    # $HOME, so nothing outside what this stage created is ever a candidate.
    local dir target
    while IFS= read -r -d '' dir; do
        dir="$HOME${dir#"$REPO_DIR"/dotfiles}"
        [ -d "$dir" ] || continue
        while IFS= read -r -d '' dst; do
            target="$(readlink "$dst")"
            case "$target" in "$REPO_DIR"/dotfiles/*) ;; *) continue ;; esac
            # -e follows the link, so this is false exactly when it is broken.
            if [ ! -e "$dst" ]; then
                rm -f "$dst"
                warn "stale link removed: ${dst#"$HOME"/}"
                pruned=$((pruned + 1))
            fi
        done < <(find "$dir" -maxdepth 1 -type l -print0 2>/dev/null)
    done < <(find "$REPO_DIR/dotfiles" -type d -print0)

    # Said out loud, because a stage whose whole job is skipping work looks
    # identical to a stage that silently did nothing.
    info "$linked linked, $already already correct, $pruned stale removed"

    # The state dir .zshrc/.zprofile write into, before anything runs.
    mkdir -p "$HOME/.local/state" "$HOME/Downloads"
}

# --------------------------------------------------------------------------
# System configuration
# --------------------------------------------------------------------------
# Writes $2 to $1 only when it differs, so re-runs stay quiet and nothing
# gets touched (and no daemon reloaded) for nothing.
sudo_write() {
    local dst="$1" content="$2"
    if [ -f "$dst" ] && [ "$(cat "$dst")" = "$content" ]; then
        return 1
    fi
    sudo mkdir -p "$(dirname "$dst")"
    printf '%s\n' "$content" | sudo tee "$dst" >/dev/null
    return 0
}

stage_system() {
    log "System configuration"

    # --- tty1 autologin ------------------------------------------------------
    # The base image does NOT enable getty@tty1: it has no getty.target.wants at
    # all, getty-static.service is skipped because dbus is installed, and logind
    # only spawns a getty once you switch VTs by hand. Without this the boot runs
    # to completion and then sits there with no login prompt - and the autologin
    # drop-in below has nothing to hang off.
    sudo systemctl enable getty@tty1.service >/dev/null 2>&1 || warn "could not enable getty@tty1"

    if sudo_write /etc/systemd/system/getty@tty1.service.d/autologin.conf \
         "$(sed "s/__USER__/$USER/g" "$REPO_DIR/system/etc/systemd/system/getty@tty1.service.d/autologin.conf.in")"; then
        sudo systemctl daemon-reload
        info "tty1 autologin as $USER"
    else
        info "tty1 autologin already set"
    fi

    # --- boot config ---------------------------------------------------------
    if [ -d /boot/firmware ]; then
        sudo install -m 0644 "$REPO_DIR/system/boot/firmware/phalanx.txt" /boot/firmware/phalanx.txt
        # Rather than replacing the vendor config.txt (it carries the per-model
        # ClockworkPi overlays), hook our tweaks in at the end of it, so a
        # firmware/kernel package upgrade doesn't fight us.
        if ! grep -q '^include phalanx.txt' /boot/firmware/config.txt; then
            printf '\n# --- Phalanx OS ---\ninclude phalanx.txt\n' | sudo tee -a /boot/firmware/config.txt >/dev/null
            info "config.txt now includes phalanx.txt"
        else
            info "config.txt already includes phalanx.txt"
        fi
    else
        warn "/boot/firmware not found - skipping boot config"
    fi

    # --- sticky modifiers ----------------------------------------------------
    # keyd remaps at the evdev layer, so this is a root-owned file rather than
    # a dotfile, and it applies to the TTY as much as to sway.
    if command -v keyd >/dev/null; then
        if sudo_write /etc/keyd/default.conf "$(cat "$REPO_DIR/system/etc/keyd/default.conf")"; then
            sudo systemctl enable keyd.service >/dev/null 2>&1 || true
            sudo systemctl restart keyd.service >/dev/null 2>&1 || true
            # A config keyd refuses to parse leaves the keyboard untouched
            # rather than broken - but say so, or sticky keys just quietly
            # never happen.
            if systemctl is-active --quiet keyd.service; then
                info "keyd: sticky modifiers active"
            else
                warn "keyd did not start - check: systemctl status keyd"
            fi
        else
            info "keyd config already installed"
        fi
    else
        warn "keyd not installed - no sticky modifiers (apt install keyd)"
    fi

    # --- services ------------------------------------------------------------
    sudo systemctl enable NetworkManager.service >/dev/null 2>&1 || true
    # Fails after a 90 s timeout on a device with no network configured yet,
    # and nothing here needs to wait for one.
    sudo systemctl disable NetworkManager-wait-online.service >/dev/null 2>&1 || true
    # The Raspberry Pi first-boot user wizard (on tty8) only sits in the way
    # once we already have an account.
    sudo systemctl disable userconfig.service >/dev/null 2>&1 || true
    # PipeWire is a user service - enable it for every user by default.
    sudo systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service >/dev/null 2>&1 || true
    info "services adjusted"

    # --- console font --------------------------------------------------------
    if [ -f /etc/default/console-setup ]; then
        sudo sed -i 's/^FONTFACE=.*/FONTFACE="Terminus"/;s/^FONTSIZE=.*/FONTSIZE="10x20"/' \
            /etc/default/console-setup
        info "console font: Terminus 10x20"
    fi

    # --- account -------------------------------------------------------------
    if [ "$(getent passwd "$USER" | cut -d: -f7)" != /bin/zsh ]; then
        sudo chsh -s /bin/zsh "$USER"
        info "login shell -> zsh"
    else
        info "login shell already zsh"
    fi

    # The screen lock authenticates against this account's password through
    # PAM, and tty1 autologins straight into Sway - so there is no second
    # console to kill swaylock from. An account with no password set therefore
    # cannot unlock: the way back in is ssh or holding the power button, and
    # you find that out ten minutes after the first boot, from the lock screen.
    #
    # `passwd -S` prints P / NP / L in field 2 (usable password, none, locked).
    # Only NP is a lockout - L is a deliberately disabled password, which
    # people do have alongside an ssh key, and it fails closed rather than open.
    case "$(sudo passwd -S "$USER" 2>/dev/null | awk '{print $2}')" in
        NP) warn "$USER has no password - the screen lock could not be unlocked."
            warn "  Set one now:  sudo passwd $USER"
            warn "  Or drop the lock stage from ~/.config/swayidle/config." ;;
    esac

    # Groups the hardware needs; ak-rex's default account has them, a hand-made
    # one usually doesn't. Only the ones that exist on this system.
    local added=()
    for g in audio video input render netdev plugdev dialout spi i2c gpio bluetooth; do
        if getent group "$g" >/dev/null && ! id -nG "$USER" | tr ' ' '\n' | grep -qx "$g"; then
            sudo usermod -aG "$g" "$USER"
            added+=("$g")
        fi
    done
    # An `if`, not `[ ... ] && info`: on the second run nothing is added, the
    # test is the last command in the function, and under `set -e` its failure
    # took the whole installer down one line before "Done."
    if [ ${#added[@]} -gt 0 ]; then
        info "added to groups: ${added[*]}"
    else
        info "groups already set"
    fi
}

# --------------------------------------------------------------------------
# HackerGadgets AIO v2 (opt-in)
# --------------------------------------------------------------------------
# Never part of a default run. The board is an add-on kit, and this stage
# switches GPIO rails, takes over the UART and disables the CM5's own RTC -
# all reasonable with the expansion fitted, none of it reasonable without.
#
# The dotfiles ship the integration either way: `urf` and the bar's radio
# modules print nothing when aiov2_ctl is missing, so a plain uConsole shows
# no radio UI at all and this stage is what lights it up.
stage_aio() {
    log "HackerGadgets AIO v2"

    # rtl-sdr brings the udev rules and the modprobe blacklist that keep the
    # kernel's DVB driver off the dongle; alsa-utils/pipewire-alsa are what
    # let `rtl_fm | aplay` reach the speaker through PipeWire.
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        python3 rtl-sdr alsa-utils pipewire-alsa gpsd gpsd-clients

    # aiov2_ctl drives the rails with pinctrl, which is not a Debian package -
    # it comes from raspi-utils in the Raspberry Pi archive, which a pi-gen
    # based image like this one already has configured.
    if ! command -v pinctrl >/dev/null; then
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y raspi-utils >/dev/null 2>&1 ||
            warn "no pinctrl and no raspi-utils to install it - aiov2_ctl cannot switch rails"
    fi

    # --- aiov2_ctl -----------------------------------------------------------
    # Cloned into $HOME, not /opt: its own --update runs git as the invoking
    # user (by design) and escalates only for the install step.
    local src="$HOME/.local/src/aiov2_ctl"
    if [ -d "$src/.git" ]; then
        git -C "$src" fetch --quiet origin && git -C "$src" checkout --quiet "$AIOV2_CTL_REF" &&
            git -C "$src" pull --quiet --ff-only || warn "could not update $src"
    else
        mkdir -p "$(dirname "$src")"
        git clone --quiet https://github.com/hackergadgets/aiov2_ctl.git "$src"
        git -C "$src" checkout --quiet "$AIOV2_CTL_REF"
    fi
    # --install copies itself to /usr/local/bin and enables the service that
    # restores the rails' boot state. It wants to be run from the checkout:
    # that is where it records the path its own --update will pull into.
    if ( cd "$src" && sudo python3 ./aiov2_ctl.py --install >/dev/null ); then
        info "aiov2_ctl installed (source: $src)"
    else
        warn "aiov2_ctl --install failed - the radio menus will stay hidden"
    fi

    # --- meshtui -------------------------------------------------------------
    if [ "$FORCE" = 1 ] || [ "$(dpkg-query -W -f='${Version}' meshtui 2>/dev/null)" != "$MESHTUI_VERSION" ]; then
        info "meshtui $MESHTUI_VERSION"
        local tmp; tmp="$(mktemp -d)"
        if curl -fL --retry 3 --progress-bar -o "$tmp/meshtui.deb" \
            "https://github.com/PeterGrace/meshtui/releases/download/v${MESHTUI_VERSION}/meshtui_${MESHTUI_VERSION}_arm64.deb"; then
            sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$tmp/meshtui.deb"
        else
            warn "meshtui $MESHTUI_VERSION could not be downloaded"
        fi
        rm -rf "$tmp"
    else
        info "meshtui $MESHTUI_VERSION already installed"
    fi

    # --- gpsd ----------------------------------------------------------------
    # The GPS is a plain NMEA serial device, and which serial device it is
    # depends on the compute module (HackerGadgets' guide: ttyS0 on CM4,
    # ttyAMA0 on CM5). USBAUTO stays off - the AIO's GPS is not USB, and
    # hotplugging every USB serial adapter into gpsd is not what we want.
    # Decided on the SoC, not the model string: ClockworkPi's device tree names
    # the machine after the case it is in, so "uConsole" is what /model says on
    # both modules. bcm2712 is CM5/Pi 5, bcm2711 is CM4.
    local model compat gps_dev
    model="$(cat /proc/device-tree/model 2>/dev/null | tr -d '\0' || true)"
    compat="$(cat /proc/device-tree/compatible 2>/dev/null | tr -d '\0' || true)"
    case "$compat$model" in
        *bcm2712* | *"Compute Module 5"* | *CM5*) gps_dev=/dev/ttyAMA0 ;;
        *) gps_dev=/dev/ttyS0 ;;
    esac
    if sudo_write /etc/default/gpsd "$(cat <<EOF
# Written by Phalanx OS (./install.sh aio) for: ${model:-unknown model}
START_DAEMON="true"
USBAUTO="false"
DEVICES="$gps_dev"
GPSD_OPTIONS="-n"
EOF
    )"; then
        sudo systemctl enable gpsd.socket >/dev/null 2>&1 || true
        sudo systemctl restart gpsd.socket >/dev/null 2>&1 || true
        info "gpsd -> $gps_dev"
    else
        info "gpsd already pointed at $gps_dev"
    fi

    # --- boot config ---------------------------------------------------------
    # Same trick as phalanx.txt: a separate include, so removing the board is
    # deleting one line. Skipped when the buses are already configured, which
    # is what the vendor's own board package or a hand-edited config.txt would
    # have done - a second dtoverlay for the same device is not harmless.
    if [ -d /boot/firmware ]; then
        sudo install -m 0644 "$REPO_DIR/system/boot/firmware/phalanx-aio.txt" /boot/firmware/phalanx-aio.txt
        if grep -q '^include phalanx-aio.txt' /boot/firmware/config.txt; then
            info "config.txt already includes phalanx-aio.txt"
        elif grep -qE '^\s*dtoverlay=(spi1-1cs|i2c-rtc)' /boot/firmware/config.txt; then
            warn "config.txt already sets up SPI1/RTC - not adding phalanx-aio.txt"
            warn "compare it against /boot/firmware/phalanx-aio.txt by hand"
        else
            printf '\ninclude phalanx-aio.txt\n' | sudo tee -a /boot/firmware/config.txt >/dev/null
            info "config.txt now includes phalanx-aio.txt (reboot to apply)"
        fi
    else
        warn "/boot/firmware not found - skipping AIO boot config"
    fi

    cat <<'EOF'

    The radios are on Ctrl+Space > Radio, or $mod+r.

    LoRa additionally needs meshtasticd, which owns the SX1262 and knows its
    pin map. It is not packaged for this image; HackerGadgets install it with

        sudo aiov2_ctl --add-apps        (also pulls their GUI apps)

    and it needs a region set once before it will transmit:

        meshtastic --set lora.region EU_868

EOF
}

# --------------------------------------------------------------------------
STAGES=()
while [ $# -gt 0 ]; do
    case "$1" in
        packages|tools|dotfiles|system|aio) STAGES+=("$1") ;;
        --force) FORCE=1 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown argument: $1" ;;
    esac
    shift
done
# No stage named: everything. aio joins that list only on a machine that
# already has it - see aio_present. An `if`, not `aio_present && STAGES+=(aio)`,
# for the reason spelled out at the end of stage_system: under `set -e` an
# and-list whose left side is a plain false is a live grenade in this file.
if [ ${#STAGES[@]} -eq 0 ]; then
    STAGES=(packages tools dotfiles system)
    if aio_present; then
        STAGES+=(aio)
    fi
fi

[ "$(id -u)" -ne 0 ] || die "Run this as your normal user, not as root - it calls sudo itself."
command -v sudo >/dev/null || die "sudo is required."
[ -r /etc/debian_version ] || die "This is not a Debian system."
[ "$(dpkg --print-architecture)" = arm64 ] || warn "Not arm64 - the upstream yazi/helix downloads are aarch64 only."

log "Phalanx OS installer - stages: ${STAGES[*]}"
sudo -v

for stage in "${STAGES[@]}"; do
    "stage_$stage"
done

log "Done."
cat <<EOF

    Reboot to land in the Sway session:  sudo reboot

    Dotfiles are symlinked out of $REPO_DIR - edit them in place,
    then commit. Edits to a file that is already linked are live the moment
    you save them; new files need one run to get linked, and the run to do
    that is the same one as everything else:

        git pull && ./install.sh

    It skips whatever is already in place, so it is cheap to run whenever.
EOF
