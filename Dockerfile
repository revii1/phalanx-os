FROM --platform=linux/amd64 archlinux:base-devel

RUN pacman -Sy --noconfirm \
    arch-install-scripts \
    dosfstools \
    libarchive \
    qemu-user-static \
    wget \
    git \
    parted \
    tar \
    gzip \
    zip

WORKDIR /build