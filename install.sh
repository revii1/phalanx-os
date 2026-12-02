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
FZF_TAB_VERSION="${FZF_TAB_VERSION:-v1.3.0}"
# The default Meshtastic client - an upstream release like the others here.
TERMTASTIC_VERSION="${TERMTASTIC_VERSION:-v1.1.2}"
# AIO v2 only (the `aio` stage).
MESHTUI_VERSION="${MESHTUI_VERSION:-0.13.0}"
AIOV2_CTL_REF="${AIOV2_CTL_REF:-main}"
# The official Meshtastic Debian beta channel. The board's own .deb adds this
# repo as a side effect; `stage_aio` adds it only when it is missing.
MESHTASTIC_REPO="${MESHTASTIC_REPO:-https://download.opensuse.org/repositories/network:/Meshtastic:/beta/Debian_13}"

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
  browser    LibreWolf, via its own apt repository (extrepo) - not in Debian
  tools      yazi, helix, wlctl, fzf-tab, termtastic, JetBrainsMono Nerd Font
             (upstream releases)
  dotfiles   symlink dotfiles/ into \$HOME
  system     login screen (greetd + tuigreet), boot config, keyd, services,
             console palette, shell, groups
  aio        HackerGadgets AIO v2 - aiov2_ctl, meshtasticd, rtl-sdr, meshtui,
             gpsd, the SPI/UART/RTC overlays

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

    # Tab-completion through fzf. A zsh plugin, so there is nothing to compile
    # and nothing to put on PATH - it is a directory ~/.zshrc sources one file
    # out of. Debian packages fzf itself but not this, and this is the piece
    # that turns Tab into a picker rather than a list.
    local fzftab_dir=/usr/local/share/fzf-tab
    if [ "$FORCE" = 1 ] || [ "$(cat $fzftab_dir/.phalanx-version 2>/dev/null)" != "$FZF_TAB_VERSION" ]; then
        info "fzf-tab $FZF_TAB_VERSION"
        local tmp; tmp="$(mktemp -d)"
        curl -fL --retry 3 --progress-bar -o "$tmp/fzf-tab.tar.gz" \
            "https://github.com/Aloxaf/fzf-tab/archive/refs/tags/${FZF_TAB_VERSION}.tar.gz"
        sudo rm -rf "$fzftab_dir"
        sudo mkdir -p "$fzftab_dir"
        sudo tar -xf "$tmp/fzf-tab.tar.gz" -C "$fzftab_dir" --strip-components=1
        echo "$FZF_TAB_VERSION" | sudo tee "$fzftab_dir/.phalanx-version" >/dev/null
        rm -rf "$tmp"
    else
        info "fzf-tab $FZF_TAB_VERSION already installed"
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

    # termtastic - the default Meshtastic client (chat, nodes, telemetry,
    # traceroutes and full device configuration in a terminal). Replaces
    # meshtui in the Radio menu; meshtui stays installed for anyone who wants
    # it, but `urf mesh` opens termtastic. Not packaged in Debian trixie and
    # no apt repo yet ("Debian APT: coming soon" upstream), so like the other
    # tools here it is a pinned single-binary upstream release.
    #
    # Installed in this stage - not in `aio` - on purpose: it connects to any
    # Meshtastic node, serial or meshtasticd, so it belongs on every machine,
    # board or not. The LoRa rail dance around it lives in `urf mesh` and only
    # happens when the AIO v2 board is actually there.
    #
    # It has no command-line arguments: the connection comes from its config,
    # ~/.config/termtastic/app.ron, which `urf mesh` writes on every launch
    # from the node saved in mesh.conf.
    local termtastic_dir=/opt/termtastic
    if [ "$FORCE" = 1 ] || [ "$(cat "$termtastic_dir/.phalanx-version" 2>/dev/null)" != "$TERMTASTIC_VERSION" ] \
        || ! command -v termtastic >/dev/null 2>&1; then
        info "termtastic $TERMTASTIC_VERSION"
        local tmp; tmp="$(mktemp -d)"
        if curl -fL --retry 3 --progress-bar -o "$tmp/termtastic.tar.gz" \
            "https://github.com/acelot/termtastic/releases/download/${TERMTASTIC_VERSION}/termtastic-aarch64-unknown-linux-gnu.tar.gz"; then
            sudo tar -xzf "$tmp/termtastic.tar.gz" -C "$tmp"
            sudo install -m 0755 -D "$tmp/termtastic" /usr/local/bin/termtastic
            sudo mkdir -p "$termtastic_dir"
            echo "$TERMTASTIC_VERSION" | sudo tee "$termtastic_dir/.phalanx-version" >/dev/null
        else
            warn "termtastic $TERMTASTIC_VERSION could not be downloaded"
        fi
        rm -rf "$tmp"
    else
        info "termtastic $TERMTASTIC_VERSION already installed"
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

# Same idea as sudo_write, for a file the distribution also ships (/etc/issue
# is base-files', /etc/greetd/config.toml is greetd's). Both are dpkg
# conffiles: replacing one is allowed - dpkg notices on the next upgrade of
# that package and asks, and the answer is "keep the local version" - but the
# original is worth having on disk, under the same .bak-<timestamp> name the
# dotfiles stage uses.
#
# Backed up only when no .bak-* of that file exists yet, so what is kept is the
# pristine original and not whatever this repo said last week. There is no
# marker to look for inside these files: /etc/issue is printed to the screen
# verbatim and has no comment syntax to hide one in.
install_conffile() {
    local src="$1" dst="$2" content
    content="$(cat "$src")"

    [ -f "$dst" ] && [ "$(cat "$dst")" = "$content" ] && return 1
    if [ -f "$dst" ] && ! compgen -G "$dst.bak-*" >/dev/null; then
        sudo cp -a "$dst" "$dst.$BACKUP_SUFFIX"
        warn "the packaged $dst is kept as ${dst##*/}.$BACKUP_SUFFIX"
    fi
    sudo mkdir -p "$(dirname "$dst")"
    printf '%s\n' "$content" | sudo tee "$dst" >/dev/null
    return 0
}

# Is greetd on this machine?
#
# NOT `command -v greetd`, and that is the whole point of the function. The
# Debian package puts the daemon in /usr/sbin (only agreety and the unit file
# go anywhere else), and on Debian /etc/profile only adds the sbin directories
# to root's PATH - so `command -v greetd` is false for the normal user this
# installer runs as, on a machine that has greetd installed and working. It
# cost one boot straight back into the autologin fallback to find that out.
#
# The unit file is the marker rather than the binary: it is what `systemctl
# enable greetd` needs, it is in a fixed location, and a greetd whose unit is
# missing is not one we can turn into a login screen anyway.
greetd_present() {
    [ -f /usr/lib/systemd/system/greetd.service ] && return 0
    [ -x /usr/sbin/greetd ] && return 0
    command -v greetd >/dev/null 2>&1
}

# Is keyd on this machine? Same trap as greetd, same shape, and it cost the
# same kind of afternoon: `command -v keyd` is false for the user this
# installer runs as, so the sticky-modifier block took its "not installed"
# branch on a machine with keyd 2.5.0 installed and the service running. The
# daemon then ran with no /etc/keyd/default.conf at all, which is not a broken
# keyboard but a silent one - keyd with zero configs matches zero devices and
# logs `DEVICE: ignoring` for every last one of them.
keyd_present() {
    [ -f /usr/lib/systemd/system/keyd.service ] && return 0
    [ -x /usr/sbin/keyd ] && return 0
    command -v keyd >/dev/null 2>&1
}

# --- The login screen -------------------------------------------------------
# greetd on tty1, running tuigreet, running /usr/local/bin/phalanx-session.
# Nothing here is started: greetd takes over the VT this installer is most
# likely running on, so it lands at the next boot, deliberately.
setup_login() {
    local changed=0

    # Not part of `changed`: greetd reads this at startup, there is nothing to
    # reload, and it is not running anyway - see the note above the function.
    if install_conffile "$REPO_DIR/system/etc/greetd/config.toml" /etc/greetd/config.toml; then
        info "greetd config -> tuigreet on tty1"
    fi
    # vt = 1 in that config, so the packaged unit's getty@tty7 avoidance is
    # aimed at the wrong VT - see the drop-in for what two programs on one
    # console feels like.
    if sudo_write /etc/systemd/system/greetd.service.d/phalanx.conf \
         "$(cat "$REPO_DIR/system/etc/systemd/system/greetd.service.d/phalanx.conf")"; then
        changed=1; info "greetd.service: keeps getty@tty1 off the VT"
    fi

    # The banner. Also what agetty prints on tty2-tty6, which is the point:
    # there is one file that says what this machine is.
    if install_conffile "$REPO_DIR/system/etc/issue" /etc/issue; then
        info "/etc/issue -> the Phalanx banner"
    fi

    # The session itself, and the entry tuigreet's F3 menu offers for it. Not a
    # symlink into the clone like the dotfiles: /usr/share and /usr/local are
    # read by root-owned daemons before anyone has logged in, and a login
    # screen that depends on a user's home directory being present is a login
    # screen that breaks the day that user's disk is slow to mount.
    sudo install -m 0755 "$REPO_DIR/system/usr/local/bin/phalanx-session" /usr/local/bin/phalanx-session
    sudo install -m 0644 -D "$REPO_DIR/system/usr/share/wayland-sessions/phalanx.desktop" \
        /usr/share/wayland-sessions/phalanx.desktop
    info "session: /usr/local/bin/phalanx-session (+ its F3 menu entry)"

    # Where --remember and --remember-user-session keep the last username and
    # its session. tuigreet writes them as the greeter account, and silently
    # forgets everything if the directory is not there or not its own - which
    # looks exactly like the flags not working.
    if getent passwd _greetd >/dev/null; then
        sudo install -d -o _greetd -g _greetd -m 0755 /var/cache/tuigreet
        info "tuigreet remembers the last user (/var/cache/tuigreet)"
    else
        warn "no _greetd account - greetd's package creates it; tuigreet cannot"
        warn "  remember the last user until it exists"
    fi

    # The console palette: `red` on a VT is #aa0000 until this runs, and the
    # greeter can only name colours. Cosmetic, so a missing setvtrgb is a
    # warning and not a failure - the greeter comes up in the stock palette.
    local palette=0
    if command -v setvtrgb >/dev/null; then
        if sudo_write /etc/vtrgb "$(cat "$REPO_DIR/system/etc/vtrgb")"; then palette=1; fi
        if sudo_write /etc/systemd/system/phalanx-vtrgb.service \
             "$(cat "$REPO_DIR/system/etc/systemd/system/phalanx-vtrgb.service")"; then
            changed=1; palette=1
        fi
    else
        warn "setvtrgb not installed (package: kbd) - stock console palette"
    fi

    # The other half of "exactly one way in". Removing the drop-in matters more
    # than disabling the unit: a drop-in left behind would autologin whoever
    # re-enables getty@tty1 later, on the VT the greeter is on.
    if [ -f /etc/systemd/system/getty@tty1.service.d/autologin.conf ]; then
        sudo rm -f /etc/systemd/system/getty@tty1.service.d/autologin.conf
        sudo rmdir /etc/systemd/system/getty@tty1.service.d 2>/dev/null || true
        changed=1
        info "tty1 autologin removed - the login screen replaces it"
    fi
    if systemctl is-enabled getty@tty1.service >/dev/null 2>&1; then
        sudo systemctl disable getty@tty1.service >/dev/null 2>&1 || true
        info "getty@tty1 disabled - greetd owns that VT"
    fi

    # One reload for every unit file this function touched, before anything is
    # enabled or started - systemd would otherwise be enabling the version it
    # read last boot. An `if`, not `[ ... ] && ...`: see the end of
    # stage_system for what an and-list whose left side is false does here.
    if [ "$changed" = 1 ]; then
        sudo systemctl daemon-reload
    fi

    if [ "$palette" = 1 ]; then
        sudo systemctl enable phalanx-vtrgb.service >/dev/null 2>&1 || true
        # Safe to apply right now, unlike greetd: it repaints the palette, it
        # does not take the terminal.
        sudo systemctl restart phalanx-vtrgb.service >/dev/null 2>&1 ||
            warn "setvtrgb failed - the console keeps the stock palette"
        info "console palette -> the sixteen colours in foot.ini"
    elif command -v setvtrgb >/dev/null; then
        sudo systemctl enable phalanx-vtrgb.service >/dev/null 2>&1 || true
        info "console palette already set"
    fi

    # greetd's [Install] section is only `Alias=display-manager.service`, which
    # is what graphical.target pulls in - so enabling it is not enough on an
    # image that boots to multi-user.target, and this is the line without which
    # the whole stage is a set of files nothing reads.
    sudo systemctl enable greetd.service >/dev/null 2>&1 || warn "could not enable greetd"
    if [ "$(systemctl get-default 2>/dev/null)" != graphical.target ]; then
        sudo systemctl set-default graphical.target >/dev/null 2>&1 ||
            warn "could not set graphical.target as the default"
        info "default target -> graphical.target (pulls in greetd)"
    fi
    # Enabling greetd creates exactly one thing - the display-manager alias -
    # and that symlink is the entire mechanism by which graphical.target starts
    # a login screen. Checking it turns "the greeter never came up" from a
    # reboot and a guess into a line of output here, which is worth it on a
    # stage that deliberately starts nothing it can look at.
    if [ "$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null)" \
         = "$(readlink -f /usr/lib/systemd/system/greetd.service 2>/dev/null)" ]; then
        info "login screen: greetd + tuigreet on tty1 (active after a reboot)"
    else
        warn "display-manager.service does not point at greetd - the next boot"
        warn "  would come up with no login screen. Check: systemctl enable greetd"
    fi
}

# --- No greetd: the way in Phalanx used before there was a login screen ------
setup_autologin() {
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
}

stage_system() {
    log "System configuration"

    # --- login ---------------------------------------------------------------
    # Two ways in, and exactly one of them is set up per machine: greetd with
    # tuigreet on tty1 when greetd is installed (the default since the login
    # screen landed), and the old getty autologin when it is not.
    #
    # The fallback is not dead code. `./install.sh system` on its own runs
    # before any `packages` stage on a fresh clone, `apt` can fail, and the two
    # halves must never both be enabled: a getty and greetd on the same VT read
    # the same keyboard, and the login screen looks frozen.
    if greetd_present; then
        setup_login
    else
        warn "greetd not installed - falling back to tty1 autologin"
        warn "  run ./install.sh (the packages stage installs it) for the login screen"
        setup_autologin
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
    if keyd_present; then
        # enable/start unconditionally, not only when the config changed. keyd
        # is usually installed on a machine that already has this file, so the
        # "no change" path was the common one - and it used to skip the enable
        # entirely, leaving a correct config that nothing was reading.
        sudo_write /etc/keyd/default.conf "$(cat "$REPO_DIR/system/etc/keyd/default.conf")" \
            && info "keyd config written" || info "keyd config already current"
        sudo systemctl enable keyd.service >/dev/null 2>&1 || true
        sudo systemctl restart keyd.service >/dev/null 2>&1 || true

        # A config keyd refuses to parse leaves the keyboard untouched rather
        # than broken - but say so, or sticky keys just quietly never happen.
        if systemctl is-active --quiet keyd.service; then
            info "keyd: sticky modifiers active"
            # Running is not the same as remapping. keyd's `*` matches only
            # what it classifies as a keyboard, and a node that also carries
            # pointer axes - a keyboard and trackball on one HID descriptor,
            # which is what this machine has - is classified as a mouse and
            # left alone. The unit stays green and no key changes, so say
            # where to look before that silence gets blamed on the config.
            info "  if no key changed: journalctl -u keyd -b    (no device added = not grabbed)"
        else
            warn "keyd did not start - check: systemctl status keyd"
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

    # The login screen and the screen lock both authenticate against this
    # account's password through PAM, and they are now the two doors into the
    # machine. An account with no password set is a lock screen that cannot be
    # dismissed - the way back in is ssh or holding the power button - and a
    # login screen whose only defence is that Debian's PAM stack happens to
    # ship `nullok`. You find out about the first ten minutes after the first
    # boot, from the lock screen.
    #
    # `passwd -S` prints P / NP / L in field 2 (usable password, none, locked).
    # Only NP is a lockout - L is a deliberately disabled password, which
    # people do have alongside an ssh key, and it fails closed rather than open.
    case "$(sudo passwd -S "$USER" 2>/dev/null | awk '{print $2}')" in
        NP) warn "$USER has no password - the login screen has nothing to check,"
            warn "  and the screen lock could not be unlocked at all."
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
# LibreWolf (via extrepo, not packaged in Debian trixie)
# --------------------------------------------------------------------------
# The one browser on a TUI-first machine, and it earns the exception the same
# way SDR++ does - except the other way. SDR++ is a GUI a terminal cannot
# draw; LibreWolf is a concession to the real world, for the pages nothing
# ncurses can show (tar1090's map, a login screen, a form). Everything else
# here is chosen to keep a 5" terminal enough, and it stands: yazi, w3m-less
# `urf`, readsb --interactive. The browser is the escape hatch, not the default
# way to use the machine.
#
# LibreWolf is not in Debian trixie. Its own people ship an apt repository,
# and they maintain it through `extrepo` - a small Debian helper that writes
# the right sources and keyring for the current release and architecture and
# keeps them updated, which is the same reason yazi/helix are not upstream
# .deb downloads here: nothing pinned by hand, security updates arrive as apt
# ones. extrepo is the officially supported path, not a hand-written
# /etc/apt/sources.list.d row.
stage_browser() {
    log "LibreWolf"

    if ! command -v extrepo >/dev/null 2>&1; then
        info "installing extrepo (maintains the LibreWolf apt repo)"
        sudo apt-get update -qq
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends extrepo
    fi

    # extrepo writes /etc/apt/sources.list.d/extrepo_librewolf.sources; that
    # file's presence is the whole cost of "enabled", so ask it only once.
    if [ ! -f /etc/apt/sources.list.d/extrepo_librewolf.sources ]; then
        info "enabling the LibreWolf repository"
        sudo extrepo enable librewolf
    fi

    if ! dpkg-query -W -f='${Status}' librewolf 2>/dev/null | grep -q '^install ok installed'; then
        sudo apt-get update -qq
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends librewolf \
            || warn "librewolf did not install - see the apt output above"
    else
        info "librewolf already installed"
    fi

    # Its GTK .desktop shows up in fuzzel (Ctrl+Space) on its own; nothing to
    # wire up here.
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

    # A half-configured tar1090 blocks every apt call in this stage, and the
    # error it prints ("could not find aircraft.json") has nothing to do with
    # what the stage was installing. It comes from `aiov2_ctl --add-apps`:
    # tar1090's postinst wants a decoder's aircraft.json, no decoder is
    # running, so dpkg leaves the package unpacked and apt refuses to go on.
    #
    # Phalanx does not use tar1090 - `urf adsb` runs readsb directly - so the
    # stuck package is removed rather than fed a fake JSON file. `--fix-broken`
    # then finishes whatever else the failed --add-apps left behind.
    if dpkg-query -W -f='${db:Status-Abbrev}' tar1090 2>/dev/null | grep -qE '^.[FUH]'; then
        warn "tar1090 is half-configured (left by aiov2_ctl --add-apps) and blocks apt"
        info "removing tar1090 - 'urf adsb' uses readsb directly and does not need it"
        sudo dpkg --remove --force-remove-reinstreq tar1090 >/dev/null 2>&1 ||
            sudo dpkg --purge --force-all tar1090 >/dev/null 2>&1 ||
            warn "could not remove tar1090 - run: sudo dpkg --remove --force-remove-reinstreq tar1090"
        sudo apt-get --fix-broken install -y >/dev/null 2>&1 || true
        if [ -n "$(sudo dpkg --audit 2>/dev/null)" ]; then
            warn "dpkg still reports unfinished packages:"
            sudo dpkg --audit 2>&1 | sed 's/^/  /'
        fi
    fi

    # rtl-sdr brings the udev rules and the modprobe blacklist that keep the
    # kernel's DVB driver off the dongle; alsa-utils/pipewire-alsa are what
    # let `rtl_fm | aplay` reach the speaker through PipeWire.
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        python3 rtl-sdr alsa-utils pipewire-alsa gpsd gpsd-clients readsb

    # readsb ships an enabled-by-default service, and on this machine that is a
    # daemon which starts at boot, finds no dongle because GPIO 7 is off, and
    # then restart-loops for as long as the device is up. `urf adsb` runs it on
    # demand instead, after powering the rail - the same shape as every other
    # radio here.
    #
    # This is also the answer to tar1090 and `aiov2_ctl --add-apps`: tar1090 is
    # a web UI over a decoder's aircraft.json, so with no decoder running it
    # says "could not find aircraft.json in any usual places" and its postinst
    # takes the whole --add-apps apt call down with it. readsb --interactive
    # needs no webserver, no browser and no JSON at all.
    if dpkg-query -W -f='${Status}' readsb 2>/dev/null | grep -q '^install ok installed'; then
        sudo systemctl disable --now readsb.service >/dev/null 2>&1 || true
        info "readsb installed, service disabled - 'urf adsb' powers the rail and runs it"
    fi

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

    # --- meshtasticd ---------------------------------------------------------
    # The daemon that owns the SX1262. It is the only thing that can talk to
    # the radio: the AIO v2 wires the LoRa module to SPI1, not to a USB serial
    # port, so there is no /dev/ttyACM for a client to open directly. termtastic
    # supports serial - for USB Meshtastic radios - but on this board it talks
    # to meshtasticd over 127.0.0.1:4403.
    #
    # The board's own .deb adds Meshtastic's apt repo as a side effect, and the
    # image may or may not have it. Add it only when it is absent; adding a
    # second copy of the same repo just makes apt fetch it twice.
    if ! apt-cache policy meshtasticd 2>/dev/null | grep -q 'Candidate: [0-9]'; then
        if ! grep -rqs 'download.opensuse.org/repositories/network.*Meshtastic' \
                /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null; then
            info "adding the Meshtastic apt repository"
            # The key is ASCII-armored; apt reads .asc files in trusted.gpg.d
            # directly, so this needs no gnupg on a minimal image. Download to
            # a temp file first: a failed curl piped into tee would leave an
            # empty keyring behind, which apt then complains about forever.
            local key; key="$(mktemp)"
            if curl -fsSL -o "$key" "$MESHTASTIC_REPO/Release.key"; then
                sudo install -m 0644 "$key" /etc/apt/trusted.gpg.d/meshtastic.asc
                printf 'deb %s /\n' "$MESHTASTIC_REPO" |
                    sudo tee /etc/apt/sources.list.d/meshtastic.list >/dev/null
            else
                warn "could not fetch the Meshtastic repo key"
            fi
            rm -f "$key"
        fi
        sudo apt-get update -qq || warn "apt-get update failed"
    fi

    if ! apt-cache policy meshtasticd 2>/dev/null | grep -q 'Candidate: [0-9]'; then
        warn "meshtasticd is not available from apt - the LoRa menu will have"
        warn "  nothing to talk to until the Meshtastic repo is configured"
    elif ! dpkg-query -W -f='${Status}' meshtasticd 2>/dev/null | grep -q '^install ok installed'; then
        info "meshtasticd"
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y meshtasticd ||
            warn "meshtasticd did not install - the LoRa menu will have nothing to talk to"
    else
        info "meshtasticd already installed ($(dpkg-query -W -f='${Version}' meshtasticd 2>/dev/null))"
    fi

    # The AIO v2 profile: chip, SPI device and the IRQ/Busy/Reset GPIOs. The
    # packaged config.yaml knows none of them, so without this fragment the
    # daemon starts, finds no sx1262 and exits - which is exactly the "not
    # answering on 127.0.0.1:4403" that `urf mesh` reports.
    if [ -d /etc/meshtasticd ]; then
        sudo install -m 0644 -D "$REPO_DIR/system/etc/meshtasticd/config.d/aio-v2-lora.yaml" \
            /etc/meshtasticd/config.d/aio-v2-lora.yaml
        info "meshtasticd: AIO v2 SX1262 profile installed"
    fi

    # Never at boot: the LoRa rail is off at boot, and a daemon that starts
    # before the rail is powered fails five times in ten seconds and then sits
    # on systemd's start-limit-hit for the rest of the boot. `urf mesh` powers
    # GPIO16 first, and aiov2_ctl starts the service in the same breath.
    # reset-failed clears a limit hit left by an earlier boot or by a manual
    # install whose postinst enabled the unit.
    if command -v systemctl >/dev/null; then
        sudo systemctl disable --now meshtasticd.service >/dev/null 2>&1 || true
        sudo systemctl reset-failed meshtasticd.service >/dev/null 2>&1 || true
        info "meshtasticd: on-demand only - 'urf mesh' powers the rail and starts it"
    fi

    # --- sudoers -------------------------------------------------------------
    # aiov2_ctl starts meshtasticd with `sudo -n`, and -n never prompts. On a
    # machine whose sudo wants a password the start fails silently and the
    # 4403 wait times out - the exact failure `urf mesh` reports. This rule is
    # scoped to the meshtasticd unit; every other sudo call still prompts.
    #
    # Validated with visudo before it lands: a broken file in sudoers.d can
    # take sudo away entirely, so a failed check must leave the system alone.
    if command -v visudo >/dev/null; then
        local rule; rule="$(mktemp)"
        sed "s/__USER__/$USER/g" "$REPO_DIR/system/etc/sudoers.d/phalanx-meshtasticd.in" >"$rule"
        if sudo visudo -cf "$rule" >/dev/null 2>&1; then
            if sudo install -m 0440 -o root -g root "$rule" /etc/sudoers.d/phalanx-meshtasticd; then
                info "sudo: meshtasticd start/stop without a password (that unit only)"
            else
                warn "could not install the sudoers rule - aiov2_ctl will need a password"
            fi
        else
            warn "sudoers rule failed validation - not installed"
        fi
        rm -f "$rule"
    else
        warn "visudo not found - aiov2_ctl cannot start meshtasticd without a prompt"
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

    # --- SDR++ Brown ---------------------------------------------------------
    # The one GUI on a TUI-first machine, and it earns the exception: a
    # waterfall is the thing a terminal genuinely cannot draw. sannysanoff's
    # Brown fork rather than upstream SDR++ because it publishes a build for
    # this exact platform - sdrpp_debian_trixie_aarch64.deb, no compiling on a
    # CM5 and no bullseye binary hoping trixie's libraries still fit.
    #
    # Installed here rather than by `aiov2_ctl --add-apps`, which is what
    # HackerGadgets suggest: that pulls their whole GUI bundle and is not
    # something this repo can pin, check or repair when it fails.
    #
    # No version pin, which is upstream's shape rather than an oversight: the
    # tag is `stable` and its assets are replaced in place, so there is no
    # version string to compare against without downloading first. The skip is
    # therefore "installed at all", and `./install.sh --force aio` is how you
    # update it.
    #
    # Its declared Depends are five -dev packages (libfftw3-dev, libglfw3-dev,
    # libvolk-dev, librtaudio-dev, libzstd-dev) and the payload carries the
    # IT++ headers as well - a few MB of headers this machine will never
    # compile against. That is upstream's packaging; the alternative is
    # building SDR++ on the device, which is not a trade worth making.
    # HackerGadgets ship the same program under their own package name,
    # `sdrpp-brown`, from the apt repo the base image already has configured -
    # it is what `aiov2_ctl --add-apps` installs. Two packages, one program,
    # and both put a binary at the same path: installing ours on top of theirs
    # is a dpkg file conflict, not a second copy.
    #
    # Theirs wins where it is already present. It is described as preconfigured
    # for this board, and picking a fight with the package manager over which
    # SDR++ is the real one is not a fight worth having. `urf sdrpp` looks for
    # the binary, not the package, so the menu entry works either way.
    if dpkg-query -W -f='${Status}' sdrpp-brown 2>/dev/null | grep -q '^install ok installed'; then
        info "SDR++ already present as sdrpp-brown (HackerGadgets) - left alone"
    elif [ "$FORCE" = 1 ] || ! dpkg-query -W -f='${Status}' sdrpp 2>/dev/null | grep -q '^install ok installed'; then
        info "SDR++ Brown"
        local tmp; tmp="$(mktemp -d)"
        if curl -fL --retry 3 --progress-bar -o "$tmp/sdrpp.deb" \
            "https://github.com/sannysanoff/SDRPlusPlus/releases/download/stable/sdrpp_debian_trixie_aarch64.deb"; then
            sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$tmp/sdrpp.deb" ||
                warn "SDR++ Brown did not install - see the apt output above"
        else
            warn "SDR++ Brown could not be downloaded"
        fi
        rm -rf "$tmp"
    else
        info "SDR++ Brown already installed ($(dpkg-query -W -f='${Version}' sdrpp 2>/dev/null)) - --force updates it"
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

    LoRa is meshtasticd on 127.0.0.1:4403. This stage installs it, gives it
    the AIO v2 pin map, and keeps it off at boot: `urf mesh` powers the LoRa
    rail and starts the daemon, then stops it when the client closes.

    meshtasticd needs a region set once before it will transmit. Set it in
    termtastic's Settings screen (Radio > LoRa mesh), or with the Meshtastic
    CLI if you have it installed:

        meshtastic --set lora.region EU_868

EOF
}

# --------------------------------------------------------------------------
STAGES=()
while [ $# -gt 0 ]; do
    case "$1" in
        packages|browser|tools|dotfiles|system|aio) STAGES+=("$1") ;;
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
    STAGES=(packages browser tools dotfiles system)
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

    Reboot to land on the login screen:  sudo reboot

    greetd takes tty1, so it starts at the next boot and not now. Log in with
    your Unix password; the session behind it is the same Sway.

    Dotfiles are symlinked out of $REPO_DIR - edit them in place,
    then commit. Edits to a file that is already linked are live the moment
    you save them; new files need one run to get linked, and the run to do
    that is the same one as everything else:

        git pull && ./install.sh

    It skips whatever is already in place, so it is cheap to run whenever.
EOF
