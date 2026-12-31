#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

# Builds Omninput Screen for LG (webOS) and Hisense (VIDAA) TVs: the Samsung app's receiver and page logic
# (tizen/core, tizen/app), with this app's connect-out network part, Media Source pictures and start-up. The same page
# with another platform.js is the Titan OS and VIZIO OS app (../titan, ../vizio), served from a web address.
#
#   ./build.sh            the page into build/app (core.wasm included), then the LG package if ares-package is there
#   ./build.sh test       the page's logic in Node against odp-check --out (connect-out)
#   ./build.sh titan      the Titan OS site into ../titan/build/site
#   ./build.sh vizio      the VIZIO OS site into ../vizio/build/site
#
# Needs what tizen/build.sh core needs (Rust with wasm32-unknown-unknown, Python, odp beside this repository or
# ODP_DIR); Node 22 or later for the test; LG's CLI (npm install -g @webos-tools/cli) for the .ipk.
set -euo pipefail
# Python: PYTHON if set, else python3, else python (Debian and Ubuntu have only python3).
python=${PYTHON:-$(command -v python3 || command -v python || echo python)}
here=$(cd "$(dirname "$0")" && pwd)
odp=${ODP_DIR:-$here/../../odp}
out=$here/build/app
what=${1:-all}

# The page every connect-out TV shares, into $1.
common() {
  local to=$1
  ODP_DIR="$odp" bash "$here/../tizen/build.sh" core >/dev/null
  rm -rf "$to"; mkdir -p "$to"
  cp "$here/../tizen/build/widget/core.wasm" "$to/"
  for f in screen.js ui.js keys.js sound.js style.css omninput-tile.png; do cp "$here/../tizen/app/$f" "$to/"; done
  cp "$odp/web/page/mse.js" "$to/"
  cp "$here/app/"*.html "$here/app/"*.js "$to/"
}

# A TV that runs the app from a web address (Titan OS, VIZIO OS): the page with that TV's platform.js (and head,
# app/head.html, in place of LG's webOSTV.js), each file's address carrying its content's hash so a TV never keeps an
# old one, into ../$1/build/site.
site() {
  local name=$1 dir=$here/../$1
  local to=$dir/build/site
  common "$to"
  cp "$dir/app/"*.js "$to/"
  # "Try it without a computer", where the TV's app has it.
  if grep -q '"sample.bin"' "$to/platform.js"; then cp "$here/sample/sample.bin" "$to/"; fi
  "$python" - "$to" "$dir/app/head.html" <<'PY'
import hashlib, pathlib, re, sys
to, head = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
h = lambda f: hashlib.sha256((to / f).read_bytes()).hexdigest()[:10]
main = (to / "main.js").read_text(encoding="utf-8")
assert '"core.wasm"' in main
(to / "main.js").write_text(main.replace('"core.wasm"', '"core.wasm?v=' + h("core.wasm") + '"'), encoding="utf-8", newline="\n")
platform = (to / "platform.js").read_text(encoding="utf-8")
if '"sample.bin"' in platform:
    (to / "platform.js").write_text(platform.replace('"sample.bin"', '"sample.bin?v=' + h("sample.bin") + '"'), encoding="utf-8", newline="\n")
page = (to / "index.html").read_text(encoding="utf-8")
extra = head.read_text(encoding="utf-8").strip() if head.exists() else ""
page = re.sub(r"<!-- LG's webOS library.*?<script src=\"webOSTV.js\"[^\n]*\n", lambda m: extra + "\n" if extra else "", page, flags=re.S)
assert "webOSTV" not in page
page = re.sub(r'((?:src|href)=")([\w.-]+\.(?:js|css|png))(")', lambda m: m.group(1) + m.group(2) + "?v=" + h(m.group(2)) + m.group(3), page)
(to / "index.html").write_text(page, encoding="utf-8", newline="\n")
PY
  # For Cloudflare Pages (omninput.tv): the page itself is always asked for again; the files it names carry their
  # hash, so they keep. No Strict-Transport-Security: the site must stay plain http (README).
  printf '/\n  Cache-Control: no-cache\n/index.html\n  Cache-Control: no-cache\n/*.js\n  Cache-Control: public, max-age=31536000, immutable\n/*.css\n  Cache-Control: public, max-age=31536000, immutable\n/*.wasm\n  Cache-Control: public, max-age=31536000, immutable\n/*.bin\n  Cache-Control: public, max-age=31536000, immutable\n' > "$to/_headers"
  echo "$name site in $to"
}

page() {
  common "$out"
  # LG's webOSTV.js 1.2.13 (Apache 2.0, from LG's webOS-TV-app-samples): its services, here the TV's address.
  cp "$here/app/webostv/webOSTV.js" "$here/app/webostv/LICENSE-2.0.txt" "$out/"
  # LG: its icons (80 and 130 square, solid background as LG's QA asks: ../tools/make-lg-icons.py) and app description.
  cp "$here/assets/icon.png" "$here/assets/largeIcon.png" "$out/"
  "$python" - "$out" <<'PY'
import json, sys
out = sys.argv[1]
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
  titan|vizio) site "$what" ;;
  all)
    page
    if command -v ares-package >/dev/null 2>&1; then
      ares-package -o "$here/build" "$out" && echo "LG package in $here/build"
      # LG's Full HD models take only a package that says 1280x720 (the page fits any size): the same page, in build/720.
      rm -rf "$here/build/720" && mkdir -p "$here/build/720" && cp -r "$out" "$here/build/720/app"
      sed -i 's/"1920x1080"/"1280x720"/' "$here/build/720/app/appinfo.json"
      ares-package -o "$here/build/720" "$here/build/720/app" && echo "LG Full HD package in $here/build/720"
    else
      echo "ares-package not found: the page is built, the .ipk isn't (npm install -g @webos-tools/cli)"
    fi
    ;;
  *) echo "usage: $0 [all|test|titan|vizio]" >&2; exit 2 ;;
esac
