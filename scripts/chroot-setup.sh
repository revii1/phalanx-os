#!/usr/bin/env bash
#
# Runs INSIDE the target rootfs (chroot). Everything here is Debian-native.
#
set -euo pipefail

PHALANX_USER="${PHALANX_USER:-uconsole}"
PHALANX_PASS="${PHALANX_PASS:-uconsole}"
PHALANX_HOST="${PHALANX_HOST:-uconsole}"
# The base image ships a `pi` account with a preset password and sudo rights.
# Locking it leaves exactly one way in. Set to 0 to keep it usable.
LOCK_BASE_USER="${LOCK_BASE_USER:-1}"

# Not in Debian trixie - pulled from upstream releases. Bump here.
YAZI_VERSION="${YAZI_VERSION:-26.5.6}"
HELIX_VERSION="${HELIX_VERSION:-25.07.1}"
NERD_FONTS_VERSION="${NERD_FONTS_VERSION:-v3.5.0}"

export DEBIAN_FRONTEND=noninteractive
export LC_ALL=C

log() { echo "    --- $*"; }

# ---------------------------------------------------------------------------
log "Updating apt (Debian + raspberrypi.com + ak-rex repos from the base image)"
apt-get update -qq

log "Installing packages from packages.list"
mapfile -t PKGS < <(grep -vE '^\s*(#|$)' /tmp/packages.list)
apt-get install -y --no-install-recommends "${PKGS[@]}"

# ---------------------------------------------------------------------------
log "Installing yazi $YAZI_VERSION (not packaged in Debian)"
# The upstream .deb declares ffmpeg, imagemagick, ghostscript & friends as hard
# Depends (~500 MB of preview machinery). Upstream's plain binary archive plus
# the handful of helpers we actually want (see packages.list) keeps the image
# lean - same as Arch, where those are optional deps.
curl -fL --retry 3 -o /tmp/yazi.zip \
    "https://github.com/sxyazi/yazi/releases/download/v${YAZI_VERSION}/yazi-aarch64-unknown-linux-gnu.zip"
rm -rf /tmp/yazi-unpack
mkdir -p /tmp/yazi-unpack
unzip -q /tmp/yazi.zip -d /tmp/yazi-unpack
install -m 0755 /tmp/yazi-unpack/*/yazi /tmp/yazi-unpack/*/ya /usr/local/bin/
rm -rf /tmp/yazi.zip /tmp/yazi-unpack
# Debian ships fd as `fdfind`; yazi (and muscle memory) look for `fd`.
[ -x /usr/bin/fdfind ] && ln -sf /usr/bin/fdfind /usr/local/bin/fd

log "Installing helix $HELIX_VERSION (not packaged in Debian)"
curl -fL --retry 3 -o /tmp/helix.tar.xz \
    "https://github.com/helix-editor/helix/releases/download/${HELIX_VERSION}/helix-${HELIX_VERSION}-aarch64-linux.tar.xz"
rm -rf /opt/helix
mkdir -p /opt/helix
tar -xf /tmp/helix.tar.xz -C /opt/helix --strip-components=1
ln -sf /opt/helix/hx /usr/local/bin/hx
# `hx` resolves its runtime next to the real binary, but be explicit anyway.
echo 'export HELIX_RUNTIME=/opt/helix/runtime' > /etc/profile.d/helix.sh
rm -f /tmp/helix.tar.xz

log "Installing JetBrainsMono Nerd Font $NERD_FONTS_VERSION"
curl -fL --retry 3 -o /tmp/JetBrainsMono.tar.xz \
    "https://github.com/ryanoasis/nerd-fonts/releases/download/${NERD_FONTS_VERSION}/JetBrainsMono.tar.xz"
rm -rf /usr/local/share/fonts/JetBrainsMonoNerdFont
mkdir -p /usr/local/share/fonts/JetBrainsMonoNerdFont
tar -xf /tmp/JetBrainsMono.tar.xz -C /usr/local/share/fonts/JetBrainsMonoNerdFont
rm -f /tmp/JetBrainsMono.tar.xz
fc-cache -f >/dev/null

# ---------------------------------------------------------------------------
log "Host name and services"
echo "$PHALANX_HOST" > /etc/hostname
sed -i "s/\bclockworkpi\b/$PHALANX_HOST/g" /etc/hosts

systemctl enable NetworkManager.service
systemctl enable ssh.service 2>/dev/null || systemctl enable sshd.service 2>/dev/null || true

# The base image does NOT enable getty@tty1: it has no getty.target.wants at
# all, getty-static.service is skipped because dbus is installed, and logind
# only spawns a getty once you switch VTs by hand. Without this the boot runs
# to completion and then just sits there with no login prompt - which is what
# our tty1 autologin drop-in hangs off. Enable it explicitly.
systemctl enable getty@tty1.service

# Fails after a 90 s timeout on a device that has no network configured yet,
# and nothing here needs to wait for one.
systemctl disable NetworkManager-wait-online.service 2>/dev/null || true

# The base image ships the Raspberry Pi first-boot user wizard (on tty8); we
# create the user ourselves, so it would only sit in the way.
systemctl disable userconfig.service 2>/dev/null || true
rm -f /etc/systemd/system/multi-user.target.wants/userconfig.service
# PipeWire is a user service - enable it for every user by default.
systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service 2>/dev/null || true

# ---------------------------------------------------------------------------
log "Creating user $PHALANX_USER"
if ! id -u "$PHALANX_USER" >/dev/null 2>&1; then
    useradd -m -s /bin/zsh "$PHALANX_USER"
fi
# Same hardware groups the base image gives its default `pi` user.
for g in adm dialout cdrom sudo audio video plugdev games users input render \
         netdev spi i2c gpio bluetooth; do
    getent group "$g" >/dev/null && usermod -aG "$g" "$PHALANX_USER"
done
echo "$PHALANX_USER:$PHALANX_PASS" | chpasswd
chsh -s /bin/zsh "$PHALANX_USER"

install -d -o "$PHALANX_USER" -g "$PHALANX_USER" \
    "/home/$PHALANX_USER/Downloads" "/home/$PHALANX_USER/.local/state"
chown -R "$PHALANX_USER:$PHALANX_USER" "/home/$PHALANX_USER"

echo "$PHALANX_USER ALL=(ALL:ALL) ALL" > /etc/sudoers.d/010-phalanx
chmod 0440 /etc/sudoers.d/010-phalanx

# Don't leave the vendor account as a second sudo-capable login with a
# password everybody knows. Its files stay put; only password auth goes away.
if [ "$LOCK_BASE_USER" = "1" ] && id -u pi >/dev/null 2>&1 && [ "$PHALANX_USER" != "pi" ]; then
    log "Locking the base image's 'pi' account"
    passwd -l pi >/dev/null
fi

# ---------------------------------------------------------------------------
log "Console font (Terminus) and boot config"
if [ -f /etc/default/console-setup ]; then
    sed -i 's/^FONTFACE=.*/FONTFACE="Terminus"/;s/^FONTSIZE=.*/FONTSIZE="10x20"/' \
        /etc/default/console-setup
fi

# Rather than replacing the vendor config.txt (it carries the per-model
# ClockworkPi overlays), hook our tweaks in at the end of it.
CONFIG_TXT=/boot/firmware/config.txt
if ! grep -q '^include phalanx.txt' "$CONFIG_TXT"; then
    printf '\n# --- Phalanx OS ---\ninclude phalanx.txt\n' >> "$CONFIG_TXT"
fi

# ---------------------------------------------------------------------------
log "Trimming"
apt-get autoremove -y
apt-get clean
rm -rf /var/lib/apt/lists/* /var/tmp/* /tmp/*.deb
: > /var/log/wtmp 2>/dev/null || true
: > /var/log/btmp 2>/dev/null || true

log "Chroot setup done"
