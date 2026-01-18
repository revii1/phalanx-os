#!/bin/bash
set -e

# === CONFIGURATION ===
IMG_NAME="uconsole.img"
IMG_SIZE="6G"
OFFSET_BOOT=1048576
SIZE_BOOT=536870912
OFFSET_ROOT=$((OFFSET_BOOT + SIZE_BOOT))

echo ">>> [1/8] Initializing image ($IMG_SIZE)..."
truncate -s $IMG_SIZE $IMG_NAME

LOOP_MAIN=$(losetup -f --show $IMG_NAME)
parted -s $LOOP_MAIN mklabel msdos
parted -s $LOOP_MAIN mkpart primary fat32 ${OFFSET_BOOT}B $((OFFSET_ROOT - 1))B
parted -s $LOOP_MAIN mkpart primary ext4 ${OFFSET_ROOT}B 100%
losetup -d $LOOP_MAIN

BOOT_DEV=$(losetup -f --show --offset $OFFSET_BOOT --sizelimit $SIZE_BOOT $IMG_NAME)
ROOT_DEV=$(losetup -f --show --offset $OFFSET_ROOT $IMG_NAME)

mkfs.vfat -F32 $BOOT_DEV > /dev/null
mkfs.ext4 -F $ROOT_DEV > /dev/null

mkdir -p mnt/root mnt/boot
mount $ROOT_DEV mnt/root
mkdir -p mnt/root/boot
mount $BOOT_DEV mnt/root/boot

echo ">>> [2/8] Downloading Arch Linux ARM..."
if [ ! -f ArchLinuxARM-rpi-aarch64-latest.tar.gz ]; then
    wget -q --show-progress http://os.archlinuxarm.org/os/ArchLinuxARM-rpi-aarch64-latest.tar.gz
fi
tar -xpf ArchLinuxARM-rpi-aarch64-latest.tar.gz -C mnt/root --numeric-owner --warning=no-unknown-keyword

echo ">>> [3/8] Preparing chroot..."
cp /usr/bin/qemu-aarch64-static mnt/root/usr/bin/
rm -f mnt/root/etc/resolv.conf
echo "nameserver 8.8.8.8" > mnt/root/etc/resolv.conf

# === COPYING OVERLAY (Your configs) ===
echo ">>> [4/8] Copying your configuration files..."
# Copy entire contents of overlay folder to system root
cp -r overlay/* mnt/root/

# Grant executable permissions to scripts
chmod +x mnt/root/home/uconsole/.local/bin/ucommander

echo ">>> [5/8] Configuring inside the system..."
cat << 'CHROOT_EOF' | arch-chroot mnt/root /bin/bash
set -e
pacman-key --init
pacman-key --populate archlinuxarm

# PeterCxy repo is already in pacman.conf (copied from overlay)
pacman -Sy --noconfirm

# Clean up conflicts
pacman -Rdd --noconfirm linux-aarch64 || true
pacman -Rdd --noconfirm uboot-raspberrypi || true
pacman -Rnsc --noconfirm linux-rpi linux-rpi-headers || true

# Kernel installation
if pacman -S --noconfirm linux-clockworkpi-git firmware-raspberrypi; then
    echo "kernel=vmlinuz-linux-clockworkpi-git" >> /boot/config.txt
    echo "initramfs initramfs-linux-clockworkpi-git.img followkernel" >> /boot/config.txt
else
    echo "!!! Fallback to linux-rpi"
    pacman -Rnsc --noconfirm linux-clockworkpi-git || true
    pacman -S --noconfirm linux-rpi firmware-raspberrypi
    echo "# Fallback kernel" >> /boot/config.txt
fi

# Package installation
pacman -S --noconfirm base-devel networkmanager sudo git zsh \
    sway swaybg foot waybar xorg-xwayland \
    yazi helix btop brightnessctl pulsemixer \
    terminus-font ttf-jetbrains-mono-nerd fuzzel

# Service configuration
echo "uconsole" > /etc/hostname
systemctl enable NetworkManager
systemctl enable sshd

# User setup
useradd -m -G wheel,video,input -s /bin/zsh uconsole
echo "uconsole:uconsole" | chpasswd
echo "root:root" | chpasswd
echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/wheel

# Permissions for uconsole files (copied from overlay as root)
chown -R uconsole:uconsole /home/uconsole/.local /home/uconsole/.config

CHROOT_EOF

echo ">>> [6/8] Cleaning up..."
rm mnt/root/usr/bin/qemu-aarch64-static
umount -R mnt/root
losetup -d $BOOT_DEV
losetup -d $ROOT_DEV

echo ">>> [7/8] Compressing..."
# Compress for easier download from GitHub Actions
zip uconsole.img.zip uconsole.img

echo ">>> SUCCESS!"