#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

# Builds the vizio site (build/site, the folder to serve) from webtv's page with app/platform.js. README.md says how
# to serve and test it.
#
#   ./build.sh            the site into build/site
#   ./build.sh test       the site in each Chromium the TVs ship against odp-check --out (CHROMIUM_DIR, see README)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
case "${1:-site}" in
  site) bash "$here/../webtv/build.sh" vizio ;;
  test) bash "$here/../webtv/build.sh" vizio && node "$here/../webtv/test/hosted.js" vizio "$here/build/site" ;;
  *) echo "usage: $0 [site|test]" >&2; exit 2 ;;
esac
