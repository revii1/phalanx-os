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

FORCE=0
BACKUP_SUFFIX="bak-$(date +%Y%m%d-%H%M%S)"

log()  { printf '\n\033[1;31m>>>\033[0m %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '    \033[1;33m!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m!!!\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
Usage: ./install.sh [options] [stage ...]

Stages (default: all of them, in this order):
  packages   apt packages from packages.list
  tools      yazi, helix, JetBrainsMono Nerd Font (upstream releases)
  dotfiles   symlink dotfiles/ into \$HOME
  system     autologin, boot config, services, shell, groups

Options:
  --force    reinstall the upstream tools even if the pinned version is there
  -h|--help  this text

Examples:
  ./install.sh                 # full install
  git pull && ./install.sh dotfiles
EOF
}

# --------------------------------------------------------------------------
# Packages
# --------------------------------------------------------------------------
stage_packages() {
    log "Installing packages from packages.list"
    mapfile -t PKGS < <(grep -vE '^\s*(#|$)' "$REPO_DIR/packages.list")
    sudo apt-get update -qq
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${PKGS[@]}"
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
    local src rel dst
    while IFS= read -r -d '' src; do
        rel="${src#"$REPO_DIR"/dotfiles/}"
        dst="$HOME/$rel"

        if [ -L "$dst" ] && [ "$(readlink -f "$dst")" = "$src" ]; then
            continue
        fi
        if [ -e "$dst" ] || [ -L "$dst" ]; then
            mv "$dst" "$dst.$BACKUP_SUFFIX"
            warn "existing $rel moved to $rel.$BACKUP_SUFFIX"
        fi
        mkdir -p "$(dirname "$dst")"
        ln -s "$src" "$dst"
        info "$rel"
    done < <(find "$REPO_DIR/dotfiles" -type f -print0)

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

    # Groups the hardware needs; ak-rex's default account has them, a hand-made
    # one usually doesn't. Only the ones that exist on this system.
    local added=()
    for g in audio video input render netdev plugdev dialout spi i2c gpio bluetooth; do
        if getent group "$g" >/dev/null && ! id -nG "$USER" | tr ' ' '\n' | grep -qx "$g"; then
            sudo usermod -aG "$g" "$USER"
            added+=("$g")
        fi
    done
    [ ${#added[@]} -gt 0 ] && info "added to groups: ${added[*]}"
}

# --------------------------------------------------------------------------
STAGES=()
while [ $# -gt 0 ]; do
    case "$1" in
        packages|tools|dotfiles|system) STAGES+=("$1") ;;
        --force) FORCE=1 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown argument: $1" ;;
    esac
    shift
done
[ ${#STAGES[@]} -eq 0 ] && STAGES=(packages tools dotfiles system)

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
    then commit. To pick up changes later: git pull (no re-run needed,
    unless new files were added - then ./install.sh dotfiles).
EOF
