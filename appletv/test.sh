#!/usr/bin/env bash
# The app's own checks, on a Mac (its logic doesn't need a TV): ./test.sh [path to odp/conformance/bars.frames]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../odp}
mkdir -p "$here/build"
xcrun swiftc -O "$here/Tests/main.swift" "$here/OmninputScreen/H264.swift" "$here/OmninputScreen/Sound.swift" -o "$here/build/tests"
"$here/build/tests" "${1:-$odp/conformance/bars.frames}"
