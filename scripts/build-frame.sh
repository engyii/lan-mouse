#!/usr/bin/env bash
# Cross-compile a headless lan-mouse daemon for the Valve Steam Frame
# (SteamOS, aarch64, glibc). Output: dist/frame/lan-mouse
#
# Builds inside a Debian bullseye container (glibc 2.31), so the binary runs
# on any aarch64 glibc >= 2.31 system. Needs only docker on the host.
#
# Environment overrides:
#   RUST_VERSION   rust toolchain for the image (default: 1.100.1)
#   IMAGE          image tag (default: lan-mouse-frame-build)
#   FEATURES       cargo feature list (default: all Linux backends, no gtk)
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
image="${IMAGE:-lan-mouse-frame-build}"
rust_version="${RUST_VERSION:-1.100.1}"
target=aarch64-unknown-linux-gnu
features="${FEATURES:-layer_shell_capture,x11_capture,libei_capture,wlroots_emulation,libei_emulation,rdp_emulation,x11_emulation,uinput_emulation}"

docker build --build-arg "RUST_VERSION=$rust_version" -t "$image" "$repo/scripts/frame"

mkdir -p "$repo/dist/frame" "$repo/target/frame-cargo-home"

docker run --rm \
  --user "$(id -u):$(id -g)" \
  -v "$repo:/src" -w /src \
  -e CARGO_HOME=/src/target/frame-cargo-home \
  -e CARGO_TARGET_DIR=/src/target/frame \
  -e HOME=/tmp \
  -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0='*' \
  "$image" \
  bash -euc "
    cargo build --locked --release --target $target \
      --no-default-features --features '$features'
    install -m 0755 target/frame/$target/release/lan-mouse dist/frame/lan-mouse
    # smoke test for the uinput backend (not needed at runtime)
    cargo build --locked --release --target $target \
      -p input-emulation --features uinput --example uinput_smoke
    install -m 0755 target/frame/$target/release/examples/uinput_smoke dist/frame/uinput_smoke
    file dist/frame/lan-mouse
    echo '--- highest GLIBC version required:'
    aarch64-linux-gnu-objdump -T dist/frame/lan-mouse | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1
    echo '--- NEEDED:'
    aarch64-linux-gnu-readelf -d dist/frame/lan-mouse | grep NEEDED
    echo '--- qemu: lan-mouse --version'
    qemu-aarch64 -L / dist/frame/lan-mouse --version
  "
echo "built $repo/dist/frame/lan-mouse"
