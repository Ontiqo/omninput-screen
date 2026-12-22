#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# The panel over a picture, driven in simulators: ./run.sh <pictures folder> <tvos|ios> <device name>
# Needs Xcode with a screen session, xcodegen, the odp repository beside this one, and build.sh's Rust.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../../odp}
out=$1; os=$2; device=$3
mkdir -p "$out"
[ "$os" = tvos ] && kind=sim platform=tvOS sdk="tvOS Simulator" || kind=ios-sim platform=iOS sdk="iOS Simulator"
[ -d "$here/../build/$kind/OmninputScreen.app" ] || "$here/../build.sh" $kind || exit 1
[ -x "$odp/target/release/odp-check" ] || cargo build -q --release --manifest-path "$odp/Cargo.toml" -p odp-check || exit 1
work=$here/../build/uitest-$os; mkdir -p "$work"
cat > "$work/project.yml" <<YML
name: PanelUITests
options: { bundleIdPrefix: app.omninput.screen, deploymentTarget: { $platform: "17.0" } }
targets:
  PanelUITests:
    type: bundle.ui-testing
    platform: $platform
    sources: [{ path: "$here/PanelTests.swift" }]
    settings: { GENERATE_INFOPLIST_FILE: YES, CODE_SIGNING_ALLOWED: NO, SWIFT_VERSION: "5.0" }
schemes:
  PanelUITests:
    build: { targets: { PanelUITests: [test] } }
    test: { targets: [PanelUITests] }
YML
(cd "$work" && xcodegen generate -q) || exit 1
id=$(xcrun simctl list devices available | grep -F "    $device (" | head -1 | grep -oE '[0-9A-F-]{36}')
[ -n "$id" ] || { echo "no simulator called $device"; exit 1; }
xcrun simctl boot "$id" 2>/dev/null; xcrun simctl bootstatus "$id" >/dev/null
xcrun simctl uninstall "$id" app.omninput.screen 2>/dev/null
xcrun simctl install "$id" "$here/../build/$kind/OmninputScreen.app"
log=$(xcrun simctl get_app_container "$id" app.omninput.screen data)/tmp/odp-check.log
# The cast, once the app has said its PIN.
( for _ in $(seq 240); do pin=$(grep -oE 'odp pin [0-9]{6}' "$log" 2>/dev/null | tail -1 | grep -oE '[0-9]{6}'); [ -n "$pin" ] && break; sleep 1; done
  sleep 1; "$odp/target/release/odp-check" 127.0.0.1:54330 "$pin" --show 150 --name Laptop --target 200 ) > "$out/cast.log" 2>&1 &
xcodebuild test -project "$work/PanelUITests.xcodeproj" -scheme PanelUITests -destination "platform=$sdk,id=$id" -resultBundlePath "$work/r.xcresult" -derivedDataPath "$work/dd" > "$out/test.log" 2>&1
code=$?
xcrun xcresulttool export attachments --path "$work/r.xcresult" --output-path "$out/pictures" >/dev/null 2>&1
grep -E "error:|Test Case|\*\* TEST" "$out/test.log"
grep -v "^input" "$out/cast.log"
xcrun simctl shutdown "$id"
exit $code
