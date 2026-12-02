#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# Checks the network thread of native/screen_native.cpp on Linux, with the computer's POSIX sockets in place of the
# TV's (which follow POSIX): listening, a computer connecting, control bytes both ways (200 kB back), media datagrams
# both ways, the computer closing, the screen closing. The WASM Player parts are stand-ins here.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$(mktemp -d)
g++ -std=c++17 -O1 -I"$here" -c "$here/../../native/screen_native.cpp" -Dmain=native_main -o "$out/sn.o"
g++ -std=c++17 -O1 -I"$here" -c "$here/net_test.cpp" -o "$out/nt.o"
g++ "$out/sn.o" "$out/nt.o" -o "$out/net_test" -pthread
"$out/net_test"
rm -rf "$out"
