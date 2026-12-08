# Build environment for the Steam Frame (aarch64) build of lan-mouse.
# Debian bullseye ships glibc 2.31, so binaries linked here need glibc <= 2.31.
FROM debian:bullseye

ARG RUST_VERSION=1.100.1

# bullseye is end-of-life; the frozen archive.debian.org copy is consistent,
# while deb.debian.org returns 404s for files listed in its indexes.
RUN printf '%s\n' \
      'deb http://archive.debian.org/debian bullseye main' \
      'deb http://archive.debian.org/debian bullseye-updates main' \
      'deb http://archive.debian.org/debian-security bullseye-security main' \
      > /etc/apt/sources.list \
 && rm -f /etc/apt/sources.list.d/* \
 && dpkg --add-architecture arm64 \
 && apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl git pkg-config file gcc libc6-dev binutils-aarch64-linux-gnu \
      gcc-aarch64-linux-gnu libc6-dev-arm64-cross \
      libc6:arm64 libc6-dev:arm64 libx11-dev:arm64 libxtst-dev:arm64 \
      qemu-user \
 && rm -rf /var/lib/apt/lists/*

ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH
RUN curl -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal \
      --default-toolchain "$RUST_VERSION" --target aarch64-unknown-linux-gnu \
 && chmod -R a+rX /usr/local/rustup /usr/local/cargo

ENV CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
    CC_aarch64_unknown_linux_gnu=aarch64-linux-gnu-gcc \
    AR_aarch64_unknown_linux_gnu=aarch64-linux-gnu-ar \
    PKG_CONFIG_ALLOW_CROSS=1 \
    PKG_CONFIG_LIBDIR=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig
