#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Builds Omninput Screen for Vega OS (Fire TV) on Ubuntu or macOS with the Vega SDK (vega on the PATH: source
# ~/vega/env) and Rust (rustup):
#
#   ./build.sh native            the receiver (vega/native: odp-receiver + DNS-SD + the MP4 muxer) for armv7 (Fire
#                                TV), x86_64 and aarch64 (the Vega Virtual Device on Intel and Apple silicon)
#   ./build.sh debug             native, then the app: app/build/<arch>-debug/omninput-screen_<arch>.vpkg
#   ./build.sh release           the same, Release (BUILD_NUMBER: the Appstore build number, raised for every upload)
#   ./build.sh test              the native tests (cargo test)
#   ./build.sh check [vpkg]      the app in the running Vega Virtual Device against odp-check (test/vvd-check.sh)
#
# ODP_DIR: the odp repository (default: beside this one).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../odp}
what=${1:-debug}
export PATH=$HOME/.cargo/bin:$PATH

# Vega's architectures (CMake's names) and Rust's targets for them: Vega OS is Linux with glibc 2.35.
targets=("armv7:armv7-unknown-linux-gnueabihf" "x86_64:x86_64-unknown-linux-gnu" "aarch64:aarch64-unknown-linux-gnu")

# The SDK's clang and sysroot as Rust's linker for an architecture (odp-receiver also builds as a shared library, so
# Cargo links for the target even though the app takes the static one).
linker() {
  local arch=$1 env sdk clang sysroot tt oe host
  sdk=${VEGA_SDK:-$(ls -d "$HOME"/vega/sdk/vega-sdk/main/* 2>/dev/null | sort -V | tail -n 1)}
  env=$sdk/workspace/env
  case $arch in
    armv7) tt=armv7a-linux-gnueabihf; oe=arm-oe-linux-gnueabi; dir=VodkaClangArmv7-1.2 ;;
    aarch64) tt=aarch64-linux-gnu; oe=aarch64-oe-linux; dir=VodkaClangAarch64-1.2 ;;
    x86_64) tt=x86_64-linux-gnu; oe=x86_64-oe-linux; dir=VodkaClangX86_64-1.2 ;;
  esac
  [ "$(uname)" = Darwin ] && host=mac || host=linux
  clang=$(ls "$env"/VodkaClang*-1.2/runtime/linux/bin/clang 2>/dev/null | head -n 1)
  [ "$host" = mac ] && clang=$(command -v clang)
  sysroot=$env/$dir/runtime/sysroot-$arch
  local gcc=$sysroot/usr/lib/$oe/11.2.0
  mkdir -p "$here/native/target"
  local w=$here/native/target/link-$arch.sh
  printf '#!/bin/sh\nexec "%s" --target=%s --sysroot="%s" -B"%s" -L"%s" -fuse-ld=lld "$@"\n' "$clang" "$tt" "$sysroot" "$gcc" "$gcc" > "$w"
  chmod +x "$w"
  echo "$w"
}

native() {
  for t in "${targets[@]}"; do
    arch=${t%%:*} triple=${t#*:}
    rustup target add "$triple" >/dev/null 2>&1 || true
    var=CARGO_TARGET_$(echo "$triple" | tr 'a-z-' 'A-Z_')_LINKER
    export "$var=$(linker "$arch")"
    cargo build -q --release --manifest-path "$here/native/Cargo.toml" --target "$triple"
    mkdir -p "$here/receiver/native/$arch"
    cp "$here/native/target/$triple/release/libomninput_screen_vega.a" "$here/receiver/native/$arch/"
  done
  echo "receiver libraries in $here/receiver/native"
}

app() {
  local type=$1
  native
  # The Turbo Module's own build (its libOdpReceiver.so for each architecture), which the app's autolinking takes.
  (cd "$here/receiver" && npm install --no-audit --no-fund --silent && npx tsc -p tsconfig.json && vega build -b "$type")
  if [ -n "${BUILD_NUMBER:-}" ]; then
    sed -i.bak "s/^build-number = .*/build-number = $BUILD_NUMBER/" "$here/app/manifest.toml" && rm -f "$here/app/manifest.toml.bak"
  fi
  cd "$here/app"
  npm install --no-audit --no-fund --silent
  npx react-native build-vega --build-type "$type"
  find "$here/app/build" -maxdepth 2 -name '*.vpkg' -newer "$here/app/package.json" -print
}

case "$what" in
  native) native ;;
  debug) app Debug ;;
  release) app Release ;;
  test) cargo test --release --manifest-path "$here/native/Cargo.toml" ;;
  check) ODP_DIR="$odp" bash "$here/test/vvd-check.sh" "${2:-}" ;;
  *) echo "usage: $0 native|debug|release|test|check [vpkg]" >&2; exit 2 ;;
esac
