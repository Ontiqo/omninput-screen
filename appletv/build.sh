#!/usr/bin/env bash
# Builds Omninput Screen for Apple TV on a Mac: the ODP receiver (Rust nightly; tvOS is a tier 3 target) and the app.
#   ./build.sh sim      the simulator (x86_64 on an Intel Mac, arm64 on Apple silicon), unsigned: build/sim/
#   ./build.sh device   an Apple TV (arm64), signed with the Apple Development identity in the keychain and the
#                       provisioning profile in PROFILE (from Xcode, once an Apple ID is signed in): build/device/
#   ./build.sh ios-sim  the same app for iPad and iPhone in the simulator: build/ios-sim/
#   ./build.sh ios      an iPad or iPhone (arm64), signed as for device: build/ios/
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
  ios-sim)
    arch=$(uname -m); [ "$arch" = arm64 ] && rust=aarch64-apple-ios-sim || rust=x86_64-apple-ios
    swift_target=$arch-apple-ios17.0-simulator; sdk=iphonesimulator; platform=iPhoneSimulator ;;
  ios)
    rust=aarch64-apple-ios; swift_target=arm64-apple-ios17.0; sdk=iphoneos; platform=iPhoneOS ;;
  *) echo "usage: build.sh sim|device|ios-sim|ios"; exit 2 ;;
esac
cargo +nightly build -q -Z build-std=std,panic_abort --release --manifest-path "$odp/Cargo.toml" -p odp-receiver --target "$rust"
out=$here/build/$kind; app=$out/OmninputScreen.app
rm -rf "$out"; mkdir -p "$app"
xcrun --sdk $sdk swiftc -O -target "$swift_target" -sdk "$(xcrun --sdk $sdk --show-sdk-path)" \
  -import-objc-header "$here/OmninputScreen/odp_receiver.h" \
  "$here"/OmninputScreen/*.swift \
  "$odp/target/$rust/release/libodp_receiver.a" \
  -o "$app/OmninputScreen"
# Apple TV (3), or iPhone and iPad (1, 2).
case "$kind" in ios*) family='<integer>1</integer><integer>2</integer>' ;; *) family='<integer>3</integer>' ;; esac
sed -e "s/__PLATFORM__/$platform/" -e "s|__FAMILY__|$family|" "$here/OmninputScreen/Info.plist" > "$app/Info.plist"
# The icon and top-shelf images (tools/make-appletv-assets.py), compiled and named in Info.plist (tvOS), or the
# iPad and iPhone icon.
if [ "${kind#ios}" = "$kind" ]; then
  xcrun actool "$here/OmninputScreen/Assets.xcassets" --compile "$app" --platform $sdk --minimum-deployment-target 17.0   --app-icon "App Icon & Top Shelf Image" --target-device tv --output-partial-info-plist "$out/assets.plist" >/dev/null
  /usr/libexec/PlistBuddy -c "Merge $out/assets.plist" "$app/Info.plist" >/dev/null
else
  xcrun actool "$here/OmninputScreen/AssetsIOS.xcassets" --compile "$app" --platform $sdk --minimum-deployment-target 17.0 --app-icon AppIcon --target-device iphone --target-device ipad --output-partial-info-plist "$out/assets.plist" >/dev/null
  /usr/libexec/PlistBuddy -c "Merge $out/assets.plist" "$app/Info.plist" >/dev/null
fi
if [ "$kind" = sim ] || [ "$kind" = ios-sim ]; then
  codesign -s - -f "$app"
else
  [ -n "${PROFILE:-}" ] || { echo "set PROFILE to the provisioning profile (.mobileprovision)"; exit 2; }
  cp "$PROFILE" "$app/embedded.mobileprovision"
  security cms -D -i "$PROFILE" > "$out/profile.plist"
  /usr/libexec/PlistBuddy -x -c "Print :Entitlements" "$out/profile.plist" > "$out/entitlements.plist"
  codesign -s "Apple Development" -f --entitlements "$out/entitlements.plist" "$app"
fi
echo "built $app"
