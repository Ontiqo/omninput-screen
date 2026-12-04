#!/bin/sh
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# A kiosk's network from omninput.txt on its boot partition (kiosk/README.md, "Network"), at every start before the
# engine: Wi-Fi switched on (Raspberry Pi OS keeps it blocked until a country is set), the country if given, and a
# Wi-Fi network to join. Once that network is saved here, its password is taken out of omninput.txt. A cable needs
# nothing; the screen's own settings (Menu, then Network) join Wi-Fi too.
set -u
txt=""
for f in /boot/firmware/omninput.txt /boot/efi/omninput.txt; do [ -f "$f" ] && txt=$f && break; done

# A setting's value as written (case kept: a network's name and password), the rest of its line.
value() {
  [ -n "$txt" ] && sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$txt" | tr -d '\r' | tail -n 1 | sed 's/[[:space:]]*$//'
}

rfkill unblock wifi 2>/dev/null || true
country=$(value wifi_country | cut -c1-2 | tr 'a-z' 'A-Z')
if [ -n "$country" ]; then
  if command -v raspi-config >/dev/null 2>&1; then
    raspi-config nonint do_wifi_country "$country" >/dev/null 2>&1 || true
  else
    iw reg set "$country" 2>/dev/null || true
  fi
fi
command -v nmcli >/dev/null 2>&1 || exit 0
nmcli radio wifi on 2>/dev/null || true

name=$(value wifi_name); password=$(value wifi_password)
[ -n "$name" ] || exit 0
con="Wi-Fi $name"
# Saved already and no new password: nothing to do (it joins by itself when in range).
if nmcli -t -f NAME connection show | grep -qxF "$con" && [ -z "$password" ]; then exit 0; fi
nmcli connection delete "$con" >/dev/null 2>&1 || true
hidden=no; [ "$(value wifi_hidden | tr 'A-Z' 'a-z')" = yes ] && hidden=yes
if [ -n "$password" ]; then
  nmcli connection add type wifi con-name "$con" ifname '*' ssid "$name" autoconnect yes 802-11-wireless.hidden "$hidden" \
    wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$password" >/dev/null
else
  nmcli connection add type wifi con-name "$con" ifname '*' ssid "$name" autoconnect yes 802-11-wireless.hidden "$hidden" >/dev/null
fi
echo "Wi-Fi network \"$name\" saved from omninput.txt."
# The password leaves the boot partition (readable from any computer) once it is saved here.
if [ -n "$password" ]; then
  sed -i 's/^\([[:space:]]*wifi_password[[:space:]]*=\).*/\1/' "$txt"
fi
nmcli --wait 30 connection up "$con" >/dev/null 2>&1 || echo "Wi-Fi network \"$name\" isn't in range or didn't accept the password yet."
exit 0
