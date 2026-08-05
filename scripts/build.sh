#!/usr/bin/env bash
#
# Phalanx OS image builder.
#
# Instead of bootstrapping a distro from scratch we start from ak-rex's
# ClockworkPi Debian image, which already carries the patched ClockworkPi
# kernel, the uConsole device-tree overlays and the audio quirk services.
# We only grow it, drop our packages in and lay our configs on top.
#
set -euo pipefail

# === CONFIGURATION ===
BASE_IMG_URL="${BASE_IMG_URL:-https://images.ak-rex.com/download/ClockworkPi-Debian-13-Trixie-lite-7.1.4.img.xz}"
# Final image size. The base image is 3 GB, which leaves no room for our
# packages; the root partition is grown to fill whatever we set here. It stays
# deliberately small - the base image expands root to the whole SD card on
# first boot, so a bigger build image would only mean a bigger download.
IMG_SIZE="${IMG_SIZE:-5G}"
OUT_NAME="${OUT_NAME:-phalanx-os}"
COMPRESS="${COMPRESS:-xz}"          # xz | none

# BUILD_DIR holds what you want to keep (base image cache, final artifact).
# WORK_DIR holds the multi-GB scratch image; `make build` points it at a
# Docker volume so the raw image never crosses the (slow, non-sparse) host
# bind mount.
BUILD_DIR="${BUILD_DIR:-build}"
WORK_DIR="${WORK_DIR:-$BUILD_DIR}"
CACHE_DIR="$BUILD_DIR/cache"
MNT="$WORK_DIR/mnt"
IMG="$WORK_DIR/${OUT_NAME}.img"
BASE_XZ="$CACHE_DIR/$(basename "$BASE_IMG_URL")"
# Decompressed base lives outside the cache dir - 3 GB is not worth caching.
BASE_IMG="$WORK_DIR/base.img"

BOOT_DEV=""
ROOT_DEV=""

log()  { echo -e "\n>>> $*"; }
die()  { echo "!!! $*" >&2; exit 1; }

cleanup() {
    local rc=$?
    # Never leave loop devices or mounts behind - they survive the container
    # and wedge the next build.
    mountpoint -q "$MNT/root" && umount -R "$MNT/root" 2>/dev/null || true
    [ -n "$ROOT_DEV" ] && losetup -d "$ROOT_DEV" 2>/dev/null || true
    [ -n "$BOOT_DEV" ] && losetup -d "$BOOT_DEV" 2>/dev/null || true
    [ $rc -ne 0 ] && echo "!!! Build failed (exit $rc)" >&2
    return $rc
}
trap cleanup EXIT

[ "$(id -u)" -eq 0 ] || die "This script needs root (it uses losetup/mount/chroot). Use 'make build'."

mkdir -p "$CACHE_DIR" "$MNT/root" "$WORK_DIR"

# ---------------------------------------------------------------------------
log "[1/8] Fetching base image (ak-rex ClockworkPi Debian 13)..."
if [ ! -f "$BASE_XZ" ]; then
    curl -fL --retry 3 --progress-bar -o "$BASE_XZ.part" "$BASE_IMG_URL"
    mv "$BASE_XZ.part" "$BASE_XZ"
else
    echo "    cached: $BASE_XZ"
fi
xz -t "$BASE_XZ" || die "Base image archive is corrupt - delete $BASE_XZ and retry."

# ---------------------------------------------------------------------------
log "[2/8] Decompressing to $IMG ($(du -h "$BASE_XZ" | cut -f1) -> $IMG_SIZE)..."
if [ ! -f "$BASE_IMG" ]; then
    xz -dc -T0 "$BASE_XZ" > "$BASE_IMG"
fi
rm -f "$IMG"
cp --sparse=always "$BASE_IMG" "$IMG"

# ---------------------------------------------------------------------------
log "[3/8] Growing image and root partition to $IMG_SIZE..."
truncate -s "$IMG_SIZE" "$IMG"
# Extend partition 2 to the end of the (now larger) file.
echo ', +' | sfdisk -q --no-reread --force -N 2 "$IMG" >/dev/null

# Partition geometry is read back from the table rather than hardcoded, so a
# future base image with a different layout still builds.
sector_size=512
boot_start=$(( $(partx -g -o START --nr 1 "$IMG" | tr -d ' ') * sector_size ))
boot_size=$((  $(partx -g -o SECTORS --nr 1 "$IMG" | tr -d ' ') * sector_size ))
root_start=$(( $(partx -g -o START --nr 2 "$IMG" | tr -d ' ') * sector_size ))
echo "    boot: offset=$boot_start size=$boot_size"
echo "    root: offset=$root_start size=to-end-of-file"

# losetup -P / kpartx need udev to materialise /dev/loopXpY, which is not
# reliable inside containers - plain offset-backed loop devices always are.
BOOT_DEV=$(losetup -f --show --offset "$boot_start" --sizelimit "$boot_size" "$IMG")
ROOT_DEV=$(losetup -f --show --offset "$root_start" "$IMG")

# The published base image ships with a zeroed primary ext4 superblock (only
# the backups are intact), so a plain mount fails. Restore it from backup
# block 32768 before doing anything else.
if ! dumpe2fs -h "$ROOT_DEV" >/dev/null 2>&1; then
    echo "    primary superblock unreadable - restoring from backup 32768"
    e2fsck -f -y -b 32768 -B 4096 "$ROOT_DEV" || [ $? -le 2 ] || die "e2fsck could not repair root fs"
fi
e2fsck -f -y "$ROOT_DEV" || [ $? -le 2 ] || die "e2fsck failed on root fs"
resize2fs "$ROOT_DEV"

# ---------------------------------------------------------------------------
log "[4/8] Mounting image..."
mount "$ROOT_DEV" "$MNT/root"
mount "$BOOT_DEV" "$MNT/root/boot/firmware"
df -h "$MNT/root" | tail -1

# ---------------------------------------------------------------------------
log "[5/8] Applying overlay..."
cp -a overlay/. "$MNT/root/"
chmod +x "$MNT/root/home/uconsole/.local/bin/"*

# ---------------------------------------------------------------------------
log "[6/8] Configuring system in chroot..."
mount --bind /dev     "$MNT/root/dev"
mount --bind /dev/pts "$MNT/root/dev/pts"
mount -t proc  proc  "$MNT/root/proc"
mount -t sysfs sysfs "$MNT/root/sys"

# Give the chroot working DNS, keeping whatever the image had.
cp -a "$MNT/root/etc/resolv.conf" "$MNT/root/etc/resolv.conf.phalanx-bak" 2>/dev/null || true
rm -f "$MNT/root/etc/resolv.conf"
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$MNT/root/etc/resolv.conf"

# Emulation is only needed when the builder itself is not aarch64 (e.g. an
# amd64 CI runner). Natively on arm64 the chroot just runs.
QEMU_COPIED=0
if [ "$(uname -m)" != "aarch64" ]; then
    [ -x /usr/bin/qemu-aarch64-static ] || die "Non-arm64 builder needs qemu-aarch64-static + binfmt_misc on the host."
    cp /usr/bin/qemu-aarch64-static "$MNT/root/usr/bin/"
    QEMU_COPIED=1
    echo "    using qemu-aarch64-static (builder is $(uname -m))"
fi

# Keep apt from starting daemons inside the chroot.
cat > "$MNT/root/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod +x "$MNT/root/usr/sbin/policy-rc.d"

install -m 0755 scripts/chroot-setup.sh "$MNT/root/tmp/chroot-setup.sh"
install -m 0644 packages.list            "$MNT/root/tmp/packages.list"
chroot "$MNT/root" /tmp/chroot-setup.sh

# ---------------------------------------------------------------------------
log "[7/8] Cleaning up chroot..."
rm -f "$MNT/root/tmp/chroot-setup.sh" "$MNT/root/tmp/packages.list" \
      "$MNT/root/usr/sbin/policy-rc.d"
if [ "$QEMU_COPIED" -eq 1 ]; then rm -f "$MNT/root/usr/bin/qemu-aarch64-static"; fi
rm -f "$MNT/root/etc/resolv.conf"
if [ -e "$MNT/root/etc/resolv.conf.phalanx-bak" ]; then
    mv "$MNT/root/etc/resolv.conf.phalanx-bak" "$MNT/root/etc/resolv.conf"
fi

df -h "$MNT/root" | tail -1
sync
umount -R "$MNT/root"
losetup -d "$ROOT_DEV"; ROOT_DEV=""
losetup -d "$BOOT_DEV"; BOOT_DEV=""

# ---------------------------------------------------------------------------
log "[8/8] Compressing..."
FINAL="$BUILD_DIR/${OUT_NAME}.img"
if [ "$COMPRESS" = "xz" ]; then
    OUT="$FINAL.xz"
    rm -f "$OUT"
    xz -T0 -9 --verbose -c "$IMG" > "$OUT"
    rm -f "$IMG"
else
    OUT="$FINAL"
    [ "$IMG" = "$OUT" ] || mv "$IMG" "$OUT"
fi
ls -lh "$OUT"

log "SUCCESS - flash $OUT to an SD card (16 GB+)."
