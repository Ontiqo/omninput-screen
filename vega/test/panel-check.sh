#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# This screen's panel over a picture (SCREENS.md), in the running Vega Virtual Device with a Release vpkg (in a Debug one
# Menu opens React Native's own menu too); needs tesseract, to read the PIN. odp-check casts
# from inside the device, and the remote's buttons come from its input injector. Pictures: test/panel-*.png.
#   test/panel-check.sh [vpkg]
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
odp=${ODP_DIR:-$here/../../odp}
vpkg=${1:-$(ls "$here"/app/build/x86_64-release/*.vpkg | head -n 1)}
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
cast=$out/panel-cast.log
caster=
trap 'kill $caster 2>/dev/null; "$vda" shell "pkill odp-check; rm -f /tmp/odp-check" >/dev/null 2>&1' EXIT
vega device terminate-app --appName "$app" >/dev/null 2>&1
vega run-app "$vpkg" "$app" -d VirtualDevice
# A Release build doesn't log the PIN: OK shows it, and it is read off the screen.
pin=
for i in 1 2 3; do
  sleep 4; press KEY_ENTER; sleep 1
  shot panel-0-pin.png
  pin=$(tesseract "$out/panel-0-pin.png" - --psm 11 2>/dev/null | tr -d ' ' | grep -oE '^[0-9]{6}$' | head -n 1)
  [ -n "$pin" ] && break
done
[ -n "$pin" ] || { echo "no PIN read (test/panel-0-pin.png)"; exit 1; }
ip=$("$vda" shell "cat /proc/net/fib_trie" | tr -d '\r' | awk '/\|--/ {a=$2} /32 host LOCAL/ && a !~ /^127\./ {print a; exit}')
"$vda" shell "/tmp/odp-check ${ip:-10.0.2.16}:54330 $pin --show 90 --name Laptop --target 200" > "$cast" 2>&1 &
caster=$!
sleep 4
shot panel-1-hint.png
last() { grep -o 'sound moved -\?[0-9]* ms' "$cast" | tail -n 1 | grep -o '\-\?[0-9]*'; }
press KEY_BACK
ok 'grep -q "key 41 true" "$cast"' "Back pressed goes to the computer"
before=$(grep -c "^key" "$cast")
press KEY_MENU
shot panel-2-open.png
press KEY_RIGHT; press KEY_RIGHT; press KEY_RIGHT; press KEY_LEFT
ok '[ "$(last)" = 10 ]' "Menu opens it, and Left and Right move the sound ($(last) ms)"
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
press KEY_MENU
press KEY_DOWN; press KEY_DOWN; press KEY_ENTER
sleep 1
ok 'grep -q "the screen ended it" "$cast"' "Stop sends the computer away"
shot panel-5-stopped.png
# At rest (look at the pictures): Menu opens the settings, Back closes them, OK held turns a meeting room's screen on.
press KEY_MENU
shot panel-6-settings.png
press KEY_BACK
hold KEY_ENTER 1500
shot panel-7-room.png
hold KEY_ENTER 1500
exit $failed
