#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# Builds Omninput Screen for Apple TV on a Mac: the ODP receiver (Rust nightly; tvOS is a tier 3 target) and the app.
#   ./build.sh sim      the simulator (x86_64 on an Intel Mac, arm64 on Apple silicon), unsigned: build/sim/
#   ./build.sh device   an Apple TV (arm64), signed with the Apple Development identity in the keychain and the
#                       provisioning profile in PROFILE (from Xcode, once an Apple ID is signed in): build/device/
#   ./build.sh ios-sim  the same app for iPad and iPhone in the simulator: build/ios-sim/
#   ./build.sh ios      an iPad or iPhone (arm64), signed as for device: build/ios/
#   ./build.sh mac      the same app for a Mac (Mac Catalyst, sandboxed, for the Mac App Store), signed ad hoc for
#                       a local try: build/mac/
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
  mac)
    arch=${ARCH:-$(uname -m)}; [ "$arch" = arm64 ] && rust=aarch64-apple-ios-macabi || rust=x86_64-apple-ios-macabi
    swift_target=$arch-apple-ios17.0-macabi; sdk=macosx; platform=MacOSX ;;
  *) echo "usage: build.sh sim|device|ios-sim|ios|mac"; exit 2 ;;
esac
cargo +nightly build -q -Z build-std=std,panic_abort --release --manifest-path "$odp/Cargo.toml" -p odp-receiver --target "$rust"
out=$here/build/$kind; app=$out/OmninputScreen.app
rm -rf "$out"; mkdir -p "$app"
# A Mac app keeps its program, settings and resources in Contents.
contents=$app; [ "$kind" = mac ] && { contents=$app/Contents; mkdir -p "$contents/MacOS" "$contents/Resources"; }
sdkpath=$(xcrun --sdk $sdk --show-sdk-path)
# Mac Catalyst finds UIKit with the iOS support in the Mac's SDK.
extra=(); [ "$kind" = mac ] && extra=(-Fsystem "$sdkpath/System/iOSSupport/System/Library/Frameworks" -I "$sdkpath/System/iOSSupport/usr/include" -L "$sdkpath/System/iOSSupport/usr/lib")
xcrun --sdk $sdk swiftc -O -target "$swift_target" -sdk "$sdkpath" ${extra[@]+"${extra[@]}"} \
  -import-objc-header "$here/OmninputScreen/odp_receiver.h" \
  "$here"/OmninputScreen/*.swift \
  "$odp/target/$rust/release/libodp_receiver.a" \
  -o "$( [ "$kind" = mac ] && echo "$contents/MacOS" || echo "$app" )/OmninputScreen"
# Apple TV (3), iPhone and iPad (1, 2), or a Mac (6, as iPad apps on a Mac).
case "$kind" in ios*) family='<integer>1</integer><integer>2</integer>' ;; mac) family='<integer>2</integer><integer>6</integer>' ;; *) family='<integer>3</integer>' ;; esac
sed -e "s/__PLATFORM__/$platform/" -e "s|__FAMILY__|$family|" "$here/OmninputScreen/Info.plist" > "$contents/Info.plist"
# What Xcode stamps into every app it builds; App Store Connect reads the SDK and Xcode from these (without them an
# upload fails as built with an unsupported Xcode, and tvOS asks for bitcode).
xcver=$(xcodebuild -version | awk 'NR==1{print $2}'); xcbuild=$(xcodebuild -version | awk 'NR==2{print $3}')
xcnum=$(echo "$xcver" | awk -F. '{printf "%d%d%d", $1, ($2==""?0:$2), ($3==""?0:$3)}')
sdkver=$(xcrun --sdk $sdk --show-sdk-version); sdkbuild=$(xcrun --sdk $sdk --show-sdk-build-version)
for kv in "DTPlatformName string $sdk" "DTPlatformVersion string $sdkver" "DTSDKName string $sdk$sdkver" \
          "DTSDKBuild string $sdkbuild" "DTPlatformBuild string $sdkbuild" "DTXcode string $(printf %04d "$xcnum")" \
          "DTXcodeBuild string $xcbuild" "DTCompiler string com.apple.compilers.llvm.clang.1_0" \
          "BuildMachineOSBuild string $(sw_vers -buildVersion)"; do
  /usr/libexec/PlistBuddy -c "Add :${kv%% *} ${kv#* }" "$contents/Info.plist" >/dev/null 2>&1 || true
done
if [ "$kind" = mac ]; then
  /usr/libexec/PlistBuddy -c "Delete :LSRequiresIPhoneOS" -c "Delete :MinimumOSVersion" -c "Add :LSMinimumSystemVersion string 14.0"     -c "Add :LSApplicationCategoryType string public.app-category.utilities" "$contents/Info.plist" >/dev/null
fi
# The icon and top-shelf images (tools/make-appletv-assets.py), compiled and named in Info.plist (tvOS), or the
# iPad and iPhone icon.
if [ "$kind" = mac ]; then
  # The Mac's icon set (tools/make-mac-icon.py: the iPad icon on macOS's grid), compiled into Assets.car and
  # AppIcon.icns in Resources.
  xcrun actool "$here/OmninputScreen/AssetsMac.xcassets" --compile "$contents/Resources" --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon --target-device mac --output-partial-info-plist "$out/assets.plist" >/dev/null
  /usr/libexec/PlistBuddy -c "Merge $out/assets.plist" "$contents/Info.plist" >/dev/null
elif [ "${kind#ios}" = "$kind" ]; then
  xcrun actool "$here/OmninputScreen/Assets.xcassets" --compile "$app" --platform $sdk --minimum-deployment-target 17.0   --app-icon "App Icon & Top Shelf Image" --target-device tv --output-partial-info-plist "$out/assets.plist" >/dev/null
  /usr/libexec/PlistBuddy -c "Merge $out/assets.plist" "$app/Info.plist" >/dev/null
else
  xcrun actool "$here/OmninputScreen/AssetsIOS.xcassets" --compile "$app" --platform $sdk --minimum-deployment-target 17.0 --app-icon AppIcon --target-device iphone --target-device ipad --output-partial-info-plist "$out/assets.plist" >/dev/null
  /usr/libexec/PlistBuddy -c "Merge $out/assets.plist" "$app/Info.plist" >/dev/null
fi
if [ "$kind" = sim ] || [ "$kind" = ios-sim ]; then
  codesign -s - -f "$app"
elif [ "$kind" = mac ]; then
  # Sandboxed (as the Mac App Store asks): it listens for computers and talks to them on the network, nothing else.
  cat > "$out/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.app-sandbox</key><true/>
  <key>com.apple.security.network.server</key><true/>
  <key>com.apple.security.network.client</key><true/>
</dict></plist>
PLIST
  codesign -s "${SIGN_IDENTITY:--}" -f --entitlements "$out/entitlements.plist" "$app"
elif [ -n "${NO_SIGN:-}" ]; then
  # NO_SIGN=1: left unsigned, to be signed elsewhere (rcodesign with the App Store profile, for TestFlight).
  :
else
  [ -n "${PROFILE:-}" ] || { echo "set PROFILE to the provisioning profile (.mobileprovision)"; exit 2; }
  cp "$PROFILE" "$app/embedded.mobileprovision"
  security cms -D -i "$PROFILE" > "$out/profile.plist"
  /usr/libexec/PlistBuddy -x -c "Print :Entitlements" "$out/profile.plist" > "$out/entitlements.plist"
  codesign -s "Apple Development" -f --entitlements "$out/entitlements.plist" "$app"
fi
echo "built $app"
