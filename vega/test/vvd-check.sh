#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Omninput Screen in the running Vega Virtual Device against odp-check: installs and starts the app, presses OK on
# the remote (the device's input injector, inputd-cli) so the resting screen shows a PIN, reads it from the device's
# log, then runs odp-check inside the virtual device against its own address (the virtual device is behind QEMU's NAT,
# which lets no UDP in, so the "computer" runs beside the app), pressing OK again while the picture shows for
# Interactive.
# Screenshots come from the emulator's console (test/out-*.png).
#
#   test/vvd-check.sh [vpkg]      (vega virtual-device start first, with its window; ODP_DIR: the odp repository)
# A Debug vpkg: a Release build doesn't log the PIN. For a Release build, press OK, read the PIN off the screen and run
# odp-check in the device by hand (vda shell "/tmp/odp-check <address>:54330 <PIN> --key 40").
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
odp=${ODP_DIR:-$here/../../odp}
vpkg=${1:-$(ls "$here"/app/build/x86_64-debug/*.vpkg | head -n 1)}
app=app.omninput.screen.main
sdk=${VEGA_SDK:-$(ls -d "$HOME"/vega/sdk/vega-sdk/main/* | sort -V | tail -n 1)}
vda=$sdk/bin/tools/vda
out=$here/test
export PATH=$HOME/.cargo/bin:$PATH

# A screenshot through the emulator's console (the device's own screenshooter can't write as the shell's user).
shot() {
  local dir; dir=$(mktemp -d)
  { echo "auth $(cat "$HOME/.emulator_console_auth_token")"; sleep 0.5; echo "screenrecord screenshot $dir"; sleep 3; echo quit; } |
    nc -q 2 127.0.0.1 5554 >/dev/null 2>&1 || true
  mv "$dir"/*.png "$out/$1" 2>/dev/null || true
  rm -rf "$dir"
}
press() { "$vda" shell "inputd-cli button_press $1" >/dev/null 2>&1 || true; }

echo "== odp-check, static for the virtual device"
rustup target add x86_64-unknown-linux-musl >/dev/null 2>&1 || true
cargo build -q --release --manifest-path "$odp/Cargo.toml" -p odp-check --target x86_64-unknown-linux-musl
"$vda" push "$odp/target/x86_64-unknown-linux-musl/release/odp-check" /tmp/odp-check >/dev/null
"$vda" shell chmod 755 /tmp/odp-check

echo "== the app"
log=$(mktemp)
vega device terminate-app --appName "$app" >/dev/null 2>&1 || true
vega device start-log-stream > "$log" 2>&1 &
logger=$!
sleep 3
trap 'kill $logger 2>/dev/null || true; rm -f "$log"; "$vda" shell "rm -f /tmp/odp-check" >/dev/null 2>&1 || true' EXIT
vega run-app "$vpkg" "$app" -d VirtualDevice
sleep 8
shot out-started.png
pin=""
for i in $(seq 45); do
  [ $((i % 5)) = 1 ] && press KEY_ENTER
  pin=$(grep -o '"pin":"[0-9]\{6\}"' "$log" | tail -n 1 | grep -o '[0-9]\{6\}') || true
  [ -n "$pin" ] && break
  sleep 1
done
if [ -z "$pin" ]; then
  echo "no PIN in the log; the app's lines:"
  grep -E 'OdpReceiver|omninput' "$log" | grep -v -E 'SurfaceTelemetry|GWSI_LOG|resmgr' | tail -40
  exit 1
fi
echo "PIN $pin"
shot out-resting.png
port=""
for hex in $("$vda" shell "cat /proc/net/tcp" | tr -d '\r' | awk 'NR>1 && $4=="0A" {split($2,a,":"); print a[2]}'); do
  p=$((16#$hex)); if [ "$p" -ge 54330 ] && [ "$p" -le 54332 ]; then port=$p; break; fi
done
# Its address on the network: Vega OS refuses connections to an app's port over 127.0.0.1 (EHOSTUNREACH), as it
# would from another app; the device's own address goes the way a computer on the network comes.
ip=$("$vda" shell "cat /proc/net/fib_trie" | tr -d '\r' | awk '/\|--/ {a=$2} /32 host LOCAL/ && a !~ /^127\./ {print a; exit}')
echo "listening on ${ip:=10.0.2.16}:${port:=54330}"

echo "== odp-check in the virtual device"
( for i in $(seq 10); do
    sleep 4
    [ "$i" = 2 ] && shot out-showing.png
    press KEY_ENTER
  done ) &
presser=$!
set +e
"$vda" shell "/tmp/odp-check $ip:$port $pin --key 40; echo odp-check-exit=\$?" | tr -d '\r' | tee "$out/out-check.txt"
set -e
code=$(grep -o 'odp-check-exit=[0-9]*' "$out/out-check.txt" | cut -d= -f2)
kill $presser 2>/dev/null || true
wait $presser 2>/dev/null || true
echo "== the app's lines"
grep -o 'OdpReceiver: .*' "$log" | tail -12 || true
exit "${code:-1}"
