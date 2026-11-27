#!/usr/bin/env bash
# Builds Omninput Screen for LG (webOS) and Hisense (VIDAA) TVs: the Samsung app's receiver and page logic
# (tizen/core, tizen/app), with this app's connect-out network part, Media Source pictures and start-up.
#
#   ./build.sh            the page into build/app (core.wasm included), then the LG package if ares-package is there
#   ./build.sh test       the page's logic in Node against odp-check --out (connect-out)
#
# Needs what tizen/build.sh core needs (Rust with wasm32-unknown-unknown, Python, odp beside this repository or
# ODP_DIR); Node 22 or later for the test; LG's CLI (npm install -g @webos-tools/cli) for the .ipk.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../odp}
out=$here/build/app
what=${1:-all}

page() {
  ODP_DIR="$odp" bash "$here/../tizen/build.sh" core >/dev/null
  rm -rf "$out"; mkdir -p "$out"
  cp "$here/../tizen/build/widget/core.wasm" "$out/"
  for f in screen.js ui.js keys.js sound.js style.css omninput-tile.png; do cp "$here/../tizen/app/$f" "$out/"; done
  cp "$odp/web/page/mse.js" "$out/"
  cp "$here/app/"*.html "$here/app/"*.js "$out/"
  # LG's webOSTV.js 1.2.13 (Apache 2.0, from LG's webOS-TV-app-samples): its services, here the TV's address.
  cp "$here/app/webostv/webOSTV.js" "$here/app/webostv/LICENSE-2.0.txt" "$out/"
  # LG: its app description and icons (80 and 130 square) from the Omninput tile.
  python - "$here/../tizen/app/icon.png" "$out" <<'PY'
import json, sys
from PIL import Image
src, out = sys.argv[1], sys.argv[2]
im = Image.open(src).convert("RGBA")
side = min(im.size)
im = im.crop(((im.width - side) // 2, (im.height - side) // 2, (im.width + side) // 2, (im.height + side) // 2))
for name, n in (("icon.png", 80), ("largeIcon.png", 130)):
    im.resize((n, n), Image.LANCZOS).save(f"{out}/{name}")
json.dump({"id": "app.omninput.screen", "version": "1.0.0", "vendor": "Ontiqo", "type": "web", "main": "index.html",
           "title": "Omninput Screen", "icon": "icon.png", "largeIcon": "largeIcon.png", "bgColor": "#0A1016",
           "resolution": "1920x1080", "disallowScrollingInMainFrame": True,
           # The connection manager's getStatus (the TV's address, to look for computers on its network).
           "requiredACG": ["network.query"]}, open(f"{out}/appinfo.json", "w"), indent=2)
PY
  echo "page in $out"
}

case "$what" in
  test)
    ODP_DIR="$odp" bash "$here/../tizen/build.sh" core >/dev/null
    cargo build -q --manifest-path "$odp/Cargo.toml" -p odp-check
    exe=$odp/target/debug/odp-check; [ -f "$exe" ] || exe=$exe.exe
    node "$here/test/harness.js" "$here/../tizen/build/widget/core.wasm" "$exe"
    ;;
  all)
    page
    if command -v ares-package >/dev/null 2>&1; then
      ares-package -o "$here/build" "$out" && echo "LG package in $here/build"
    else
      echo "ares-package not found: the page is built, the .ipk isn't (npm install -g @webos-tools/cli)"
    fi
    ;;
  *) echo "usage: $0 [all|test]" >&2; exit 2 ;;
esac
