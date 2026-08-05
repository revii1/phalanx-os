#!/usr/bin/env bash
#
# Repairs the ak-rex ClockworkPi Debian image so it will actually boot.
#
# The published .img.xz is a valid archive, but the ext4 root filesystem inside
# it has a zeroed primary superblock - only the backups are intact. There is no
# initramfs in that image, so the kernel mounts root directly, fails, and panics
# before the DSI panel is ever lit: a uConsole flashed with the untouched image
# just shows a black screen. This restores the superblock from backup 32768.
#
# Flash the file this produces, then follow the README from step 2.
#
# Needs Linux tools (losetup/e2fsck). On macOS it re-executes itself inside a
# privileged Debian container - Docker is the only prerequisite.
#
set -euo pipefail

BASE_IMG_URL="${BASE_IMG_URL:-https://images.ak-rex.com/download/ClockworkPi-Debian-13-Trixie-lite-7.1.4.img.xz}"
OUT_DIR="${OUT_DIR:-build}"
COMPRESS="${COMPRESS:-xz}"          # xz | none

log()  { printf '\n\033[1;31m>>>\033[0m %s\n' "$*"; }
info() { printf '    %s\n' "$*"; }
die()  { printf '\033[1;31m!!!\033[0m %s\n' "$*" >&2; exit 1; }

# --------------------------------------------------------------------------
# Not Linux? Hand the job to a container and come back.
# --------------------------------------------------------------------------
if [ "$(uname -s)" != Linux ]; then
    command -v docker >/dev/null || die "Needs Linux, or Docker to borrow one."
    REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    log "Not Linux - running inside a privileged Debian container"
    exec docker run --rm --privileged \
        -v "$REPO_DIR":/repo \
        -e BASE_IMG_URL="$BASE_IMG_URL" -e OUT_DIR=/repo/"$OUT_DIR" -e COMPRESS="$COMPRESS" \
        -w /repo debian:trixie \
        bash -c 'apt-get update -qq && apt-get install -y -qq --no-install-recommends \
                     ca-certificates curl e2fsprogs fdisk util-linux xz-utils >/dev/null && \
                 exec /repo/tools/prepare-image.sh'
fi

for t in curl xz losetup e2fsck partx; do
    command -v "$t" >/dev/null || die "missing tool: $t"
done
[ "$(id -u)" -eq 0 ] || die "Needs root (losetup/mount)."

CACHE_DIR="$OUT_DIR/cache"
BASE_XZ="$CACHE_DIR/$(basename "$BASE_IMG_URL")"
IMG="$OUT_DIR/$(basename "${BASE_XZ%.xz}" .img)-repaired.img"
LOOP=""

cleanup() {
    mountpoint -q /mnt/phalanx-check 2>/dev/null && umount /mnt/phalanx-check || true
    [ -n "$LOOP" ] && losetup -d "$LOOP" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$CACHE_DIR"

# --------------------------------------------------------------------------
log "[1/5] Base image"
if [ ! -f "$BASE_XZ" ]; then
    curl -fL --retry 3 --progress-bar -o "$BASE_XZ.part" "$BASE_IMG_URL"
    mv "$BASE_XZ.part" "$BASE_XZ"
else
    info "cached: $BASE_XZ"
fi
xz -t "$BASE_XZ" || die "Archive is corrupt - delete $BASE_XZ and retry."
info "archive integrity OK (the damage is in the image, not the download)"

# --------------------------------------------------------------------------
log "[2/5] Decompressing"
avail_gb=$(( $(df -k --output=avail "$OUT_DIR" | tail -1) / 1024 / 1024 ))
info "free space: ${avail_gb} GB"
[ "$avail_gb" -ge 4 ] || die "Need ~4 GB free in $OUT_DIR."
rm -f "$IMG"
xz -dc -T0 "$BASE_XZ" > "$IMG"
info "$(du -h "$IMG" | cut -f1) -> $IMG"

# --------------------------------------------------------------------------
log "[3/5] Repairing the root filesystem"
root_start=$(( $(partx -g -o START --nr 2 "$IMG" | tr -d ' ') * 512 ))
info "partition 2 at byte offset $root_start"
LOOP=$(losetup -f --show --offset "$root_start" "$IMG")

if dumpe2fs -h "$LOOP" >/dev/null 2>&1; then
    info "primary superblock is already readable - nothing to restore"
else
    info "primary superblock unreadable - restoring from backup 32768"
    # e2fsck exits 1/2 when it fixed something, which is exactly the point.
    e2fsck -f -y -b 32768 -B 4096 "$LOOP" || [ $? -le 2 ] || die "could not repair root fs"
fi
e2fsck -f -y "$LOOP" || [ $? -le 2 ] || die "root fs still not clean"

# --------------------------------------------------------------------------
log "[4/5] Verifying it mounts"
mkdir -p /mnt/phalanx-check
mount -o ro "$LOOP" /mnt/phalanx-check
info "$(grep PRETTY_NAME /mnt/phalanx-check/etc/os-release | cut -d= -f2- | tr -d '\"')"
info "kernel modules: $(ls /mnt/phalanx-check/lib/modules 2>/dev/null | tr '\n' ' ')"
[ -x /mnt/phalanx-check/sbin/init ] || [ -L /mnt/phalanx-check/sbin/init ] || die "no /sbin/init - wrong partition?"
info "/sbin/init present"
umount /mnt/phalanx-check
losetup -d "$LOOP"; LOOP=""

# --------------------------------------------------------------------------
log "[5/5] Packing"
if [ "$COMPRESS" = xz ]; then
    OUT="$IMG.xz"
    rm -f "$OUT"
    xz -T0 -6 -c "$IMG" > "$OUT"
    rm -f "$IMG"
else
    OUT="$IMG"
fi
ls -lh "$OUT"

log "Done - flash $OUT with Raspberry Pi Imager (set user, Wi-Fi and SSH in the customisation dialog)."
