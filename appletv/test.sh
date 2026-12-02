#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# The app's own checks, on a Mac (its logic doesn't need a TV): ./test.sh [path to odp/conformance/bars.frames]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../odp}
mkdir -p "$here/build"
xcrun swiftc -O "$here/Tests/main.swift" "$here/OmninputScreen/H264.swift" "$here/OmninputScreen/Sound.swift" -o "$here/build/tests"
"$here/build/tests" "${1:-$odp/conformance/bars.frames}"
