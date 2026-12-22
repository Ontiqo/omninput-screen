#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# This screen's panel over a picture (SCREENS.md), in the running Vega Virtual Device with a Debug vpkg: odp-check casts
# from inside the device, and the remote's buttons come from its input injector. Pictures: test/panel-*.png.
#   test/panel-check.sh [vpkg]
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
odp=${ODP_DIR:-$here/../../odp}
vpkg=${1:-$(ls "$here"/app/build/x86_64-debug/*.vpkg | head -n 1)}
app=app.omninput.screen.main
sdk=${VEGA_SDK:-$(ls -d "$HOME"/vega/sdk/vega-sdk/main/* | sort -V | tail -n 1)}
vda=$sdk/bin/tools/vda
out=$here/test
export PATH=$HOME/.cargo/bin:$PATH
failed=0
ok() { if eval "$1"; then echo "pass $2"; else echo "FAIL $2"; failed=1; fi; }
shot() {
  local dir; dir=$(mktemp -d)
  { echo "auth $(cat "$HOME/.emulator_console_auth_token")"; sleep 0.3; echo "screenrecord screenshot $dir"; sleep 1.5; echo quit; } | nc -q 1 127.0.0.1 5554 >/dev/null 2>&1
  mv "$dir"/*.png "$out/$1" 2>/dev/null; rm -rf "$dir"
}
press() { "$vda" shell "inputd-cli button_press $1" >/dev/null 2>&1; sleep 0.4; }
hold() { "$vda" shell "inputd-cli button_press $1 --holdDuration $2" >/dev/null 2>&1; sleep 0.4; }

rustup target add x86_64-unknown-linux-musl >/dev/null 2>&1
cargo build -q --release --manifest-path "$odp/Cargo.toml" -p odp-check --target x86_64-unknown-linux-musl || exit 1
"$vda" push "$odp/target/x86_64-unknown-linux-musl/release/odp-check" /tmp/odp-check >/dev/null
"$vda" shell chmod 755 /tmp/odp-check
log=$(mktemp) cast=$out/panel-cast.log
vega device terminate-app --appName "$app" >/dev/null 2>&1
vega device start-log-stream > "$log" 2>&1 &
logger=$!
trap 'kill $logger $caster 2>/dev/null; "$vda" shell "pkill odp-check; rm -f /tmp/odp-check" >/dev/null 2>&1; rm -f "$log"' EXIT
caster=
sleep 3
vega run-app "$vpkg" "$app" -d VirtualDevice
pin=
for i in $(seq 40); do
  sleep 1
  [ $((i % 8)) = 0 ] && press KEY_ENTER
  pin=$(grep -o '"pin":"[0-9]\{6\}"' "$log" | tail -n 1 | grep -o '[0-9]\{6\}')
  [ -n "$pin" ] && break
done
[ -n "$pin" ] || { echo "no PIN in the log"; exit 1; }
ip=$("$vda" shell "cat /proc/net/fib_trie" | tr -d '\r' | awk '/\|--/ {a=$2} /32 host LOCAL/ && a !~ /^127\./ {print a; exit}')
"$vda" shell "/tmp/odp-check ${ip:-10.0.2.16}:54330 $pin --show 90 --name Laptop --target 200" > "$cast" 2>&1 &
caster=$!
sleep 4
shot panel-1-hint.png
last() { grep -o 'sound moved -\?[0-9]* ms' "$cast" | tail -n 1 | grep -o '\-\?[0-9]*'; }
press KEY_BACK
ok 'grep -q "key 41 true" "$cast"' "Back pressed goes to the computer"
before=$(grep -c "^key" "$cast")
hold KEY_BACK 1200
shot panel-2-open.png
press KEY_RIGHT; press KEY_RIGHT; press KEY_RIGHT; press KEY_LEFT
ok '[ "$(last)" = 10 ]' "Back held opens it, and Left and Right move the sound ($(last) ms)"
hold KEY_RIGHT 1500
ok '[ "$(last)" -gt 20 ]' "held, it goes on ($(last) ms)"
press KEY_DOWN; press KEY_ENTER
shot panel-3-step-off.png
press KEY_UP; press KEY_ENTER
ok '[ "$(last)" = 0 ]' "OK puts it back"
ok '[ "$(grep -c "^key" "$cast")" = "$before" ]' "the computer hears none of these keys"
press KEY_BACK
shot panel-4-closed.png
press KEY_ENTER
ok '[ "$(grep -c "^key" "$cast")" -gt "$before" ]' "Back closes it, and the remote is the computer's again"
hold KEY_BACK 1200
press KEY_DOWN; press KEY_DOWN; press KEY_ENTER
sleep 1
ok 'grep -q "the screen ended it" "$cast"' "Stop sends the computer away"
shot panel-5-stopped.png
exit $failed
