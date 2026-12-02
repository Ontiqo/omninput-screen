#!/bin/sh
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# Protected films on a PC kiosk (docs/KIOSK.md): when the kiosk's owner put "protected_films=yes" in omninput.txt on
# the boot partition, Google Chrome is installed from Google's own repository, so Cinema can play protected titles
# (Chrome carries Google's licensed Widevine; Debian's Chromium on a PC has none). Nothing of Google's is in the
# image itself. On a Pi nothing is needed: Chromium there has Raspberry Pi's licensed Widevine.
set -eu
want=""
for f in /boot/firmware/omninput.txt /boot/efi/omninput.txt; do
  if [ -f "$f" ] && grep -qiE '^[[:space:]]*protected_films[[:space:]]*=[[:space:]]*yes' "$f"; then want=1; fi
done
[ -n "$want" ] || exit 0
command -v google-chrome >/dev/null 2>&1 && exit 0
[ "$(dpkg --print-architecture)" = amd64 ] || exit 0
install -d -m 755 /etc/apt/keyrings
curl -fsSL https://dl.google.com/linux/linux_signing_key.pub -o /etc/apt/keyrings/google-chrome.asc
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/google-chrome.asc] https://dl.google.com/linux/chrome/deb/ stable main" \
  > /etc/apt/sources.list.d/google-chrome.list
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq google-chrome-stable
echo "Google Chrome installed for protected films."
