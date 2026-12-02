#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# Builds the ODP receiver (odp-receiver, Rust) for the app's three ABIs and puts it in app/src/main/jniLibs.
# Needs the Android NDK (ANDROID_NDK_HOME, or the newest under the SDK) and the odp repository beside this one
# (ODP_DIR to say elsewhere).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../odp}
sdk=${ANDROID_HOME:-${LOCALAPPDATA:-$HOME/Library}/Android/Sdk}
ndk=${ANDROID_NDK_HOME:-$(ls -d "$sdk"/ndk/* | sort -V | tail -1)}
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) bin=$ndk/toolchains/llvm/prebuilt/windows-x86_64/bin; cmd=.cmd ;;
  Darwin) bin=$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin; cmd= ;;
  *) bin=$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin; cmd= ;;
esac
build() { # rust target, clang prefix, android ABI
  local t=$1 cc=$bin/$2-clang$cmd up
  up=$(echo "$t" | tr 'a-z-' 'A-Z_')
  env "CARGO_TARGET_${up}_LINKER=$cc" "CC_${t//-/_}=$cc" "AR_${t//-/_}=$bin/llvm-ar" \
    cargo build --manifest-path "$odp/Cargo.toml" -p odp-receiver --features android --release --target "$t"
  mkdir -p "$here/app/src/main/jniLibs/$3"
  cp "$odp/target/$t/release/libodp_receiver.so" "$here/app/src/main/jniLibs/$3/"
}
build aarch64-linux-android aarch64-linux-android24 arm64-v8a
build armv7-linux-androideabi armv7a-linux-androideabi24 armeabi-v7a
# x86_64: Android on PCs and Chromebooks, x86 TV boxes, and the emulator.
build x86_64-linux-android x86_64-linux-android24 x86_64
echo "jniLibs ready"
