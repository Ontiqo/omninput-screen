#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# Builds Omninput Screen for Samsung TVs into build/widget and packages it as build/OmninputScreen.wgt.
#
#   ./build.sh            everything (core, native, package)
#   ./build.sh core       the receiver (Rust, core.wasm) and the page's files only
#   ./build.sh native     the TV's sockets and player (Samsung's Emscripten: tv.js, tv.wasm, tv.worker.js)
#   ./build.sh package    signs and packs build/widget with the Tizen Studio certificate profile $TIZEN_PROFILE
#   ./build.sh test       core, then the app's logic against odp-check on 127.0.0.1 (Node)
#
# Needs Rust with the wasm32-unknown-unknown target, Python, the odp repository beside this one (ODP_DIR to say
# elsewhere); for native, Samsung's Emscripten (emcc on PATH, or EMSDK set to its emsdk folder); for package, Tizen
# Studio's CLI (tizen, under TIZEN_STUDIO, default ~/tizen-studio) and a certificate profile.
set -euo pipefail
# Python: PYTHON if set, else python3, else python (Debian and Ubuntu have only python3).
python=${PYTHON:-$(command -v python3 || command -v python || echo python)}
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../odp}
out=$here/build/widget
what=${1:-all}

core() {
  cargo build --manifest-path "$here/core/Cargo.toml" --release --target wasm32-unknown-unknown
  mkdir -p "$out"
  "$python" "$here/wasm-for-older-tvs.py" "$here/core/target/wasm32-unknown-unknown/release/omninput_screen_tizen.wasm" "$out/core.wasm"
  cp "$here/app/"*.html "$here/app/"*.js "$here/app/"*.css "$here/app/"*.png "$here/app/config.xml" "$out/"
  # Media Source, where a TV has no WASM Player: odp's own player for the web profile.
  cp "$odp/web/page/mse.js" "$out/"
}

native() {
  local emcc=emcc
  if [ -n "${EMSDK:-}" ]; then
    # Samsung's bundle (emscripten-release-bundle/emsdk, activated once with `emsdk activate latest-fastcomp`): its
    # own Python 2 and Node, and emcc from its fastcomp tree.
    local py node
    py=$(ls -d "$EMSDK"/python/*/python-* "$EMSDK"/python/* 2>/dev/null | head -1)
    node=$(ls -d "$EMSDK"/node/*/bin 2>/dev/null | head -1)
    export PATH="$py:$node:$EMSDK/fastcomp/emscripten:$PATH"
  fi
  command -v emcc >/dev/null 2>&1 || { echo "Samsung's Emscripten isn't on PATH (set EMSDK to its emsdk folder)" >&2; exit 1; }
  mkdir -p "$out"
  # Threads: the TV's sockets can't be used from the page's main thread, and frames go to the player from a
  # thread of their own. Three run for the app's life (network, sending, player).
  $emcc -O2 -std=c++17 "$here/native/screen_native.cpp" -o "$out/tv.js" \
    -s WASM=1 -s USE_PTHREADS=1 -s PTHREAD_POOL_SIZE=4 -pthread \
    -s ENVIRONMENT_MAY_BE_TIZEN -s TOTAL_MEMORY=67108864 -s NO_EXIT_RUNTIME=1 \
    -s "EXPORTED_FUNCTIONS=['_main','_np_start','_np_alloc','_np_free','_np_send','_np_send_media','_np_close','_np_send_mdns','_np_player_level','_np_player_start','_np_player_frame','_np_player_close']"
  # Emscripten's thread glue shows a thread's messages with alert(); Samsung's store QA rejects alert used for
  # logging, so they go to the console instead.
  for f in "$out/tv.js" "$out/tv.worker.js"; do perl -pi -e 's/(?<![\w.])alert\(/console.error(/g' "$f"; done
  ! grep -q '[^.a-zA-Z_]alert(' "$out/tv.js" "$out/tv.worker.js" || { echo "alert( still in the native glue" >&2; exit 1; }
}

package() {
  local tizen=${TIZEN_STUDIO:-$HOME/tizen-studio}/tools/ide/bin/tizen
  [ -f "$tizen" ] || tizen=$tizen.bat
  [ -f "$tizen" ] || { echo "Tizen Studio's CLI isn't at ${tizen%.bat}" >&2; exit 1; }
  [ -n "${TIZEN_PROFILE:-}" ] || { echo "set TIZEN_PROFILE to a certificate profile from Tizen Studio's Certificate Manager" >&2; exit 1; }
  rm -f "$out"/*.wgt
  "$tizen" package -t wgt -s "$TIZEN_PROFILE" -- "$out"
  mv "$out"/*.wgt "$here/build/OmninputScreen.wgt"
  echo "$here/build/OmninputScreen.wgt"
}

case $what in
  core) core ;;
  native) native ;;
  package) package ;;
  test)
    core
    cargo build --manifest-path "$odp/Cargo.toml" --release -p odp-check
    node "$here/test/harness.js" "$out/core.wasm" "$odp/target/release/odp-check"
    ;;
  all) core; native; package ;;
  *) echo "usage: $0 [core|native|package|test|all]" >&2; exit 2 ;;
esac
