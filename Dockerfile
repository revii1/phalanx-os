FROM debian:trixie

# Builder toolchain for image surgery. The image is assembled by mounting the
# upstream ak-rex Debian image and chrooting into it, so the builder itself is
# Debian too - same apt, same dpkg, no cross-distro surprises.
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    dosfstools \
    e2fsprogs \
    fdisk \
    file \
    parted \
    qemu-user-static \
    util-linux \
    xz-utils \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /build
