#!/usr/bin/env bash
# Builds Omninput Screen for Apple TV on a Mac: the ODP receiver (Rust nightly; tvOS is a tier 3 target) and the app.
#   ./build.sh sim      the simulator (x86_64 on an Intel Mac, arm64 on Apple silicon), unsigned: build/sim/
#   ./build.sh device   an Apple TV (arm64), signed with the Apple Development identity in the keychain and the
#                       provisioning profile in PROFILE (from Xcode, once an Apple ID is signed in): build/device/
# ODP_DIR: the odp repository (default: beside this one).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../odp}
export PATH=$HOME/.cargo/bin:$PATH
kind=${1:-sim}
case "$kind" in
  sim)
    arch=$(uname -m); [ "$arch" = arm64 ] && rust=aarch64-apple-tvos-sim || rust=x86_64-apple-tvos
    swift_target=$arch-apple-tvos17.0-simulator; sdk=appletvsimulator; platform=AppleTVSimulator ;;
  device)
    rust=aarch64-apple-tvos; swift_target=arm64-apple-tvos17.0; sdk=appletvos; platform=AppleTVOS ;;
  *) echo "usage: build.sh sim|device"; exit 2 ;;
esac
cargo +nightly build -q -Z build-std=std,panic_abort --release --manifest-path "$odp/Cargo.toml" -p odp-receiver --target "$rust"
out=$here/build/$kind; app=$out/OmninputScreen.app
rm -rf "$out"; mkdir -p "$app"
xcrun --sdk $sdk swiftc -O -target "$swift_target" -sdk "$(xcrun --sdk $sdk --show-sdk-path)" \
  -import-objc-header "$here/OmninputScreen/odp_receiver.h" \
  "$here"/OmninputScreen/*.swift \
  "$odp/target/$rust/release/libodp_receiver.a" \
  -o "$app/OmninputScreen"
sed "s/__PLATFORM__/$platform/" "$here/OmninputScreen/Info.plist" > "$app/Info.plist"
# The icon and top-shelf images (tools/make-appletv-assets.py), compiled and named in Info.plist.
xcrun actool "$here/OmninputScreen/Assets.xcassets" --compile "$app" --platform $sdk --minimum-deployment-target 17.0   --app-icon "App Icon & Top Shelf Image" --target-device tv --output-partial-info-plist "$out/assets.plist" >/dev/null
/usr/libexec/PlistBuddy -c "Merge $out/assets.plist" "$app/Info.plist" >/dev/null
if [ "$kind" = sim ]; then
  codesign -s - -f "$app"
else
  [ -n "${PROFILE:-}" ] || { echo "set PROFILE to the provisioning profile (.mobileprovision)"; exit 2; }
  cp "$PROFILE" "$app/embedded.mobileprovision"
  security cms -D -i "$PROFILE" > "$out/profile.plist"
  /usr/libexec/PlistBuddy -x -c "Print :Entitlements" "$out/profile.plist" > "$out/entitlements.plist"
  codesign -s "Apple Development" -f --entitlements "$out/entitlements.plist" "$app"
fi
echo "built $app"
