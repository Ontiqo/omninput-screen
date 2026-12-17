#!/bin/sh
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# A kiosk's video players (kiosk/README.md, "Video players"): the image carries no video codec, so the first time the
# screen reaches the internet (a cable at first boot, or the first Wi-Fi it joins) this fetches them, and keeps trying
# until they're all here:
#   - Cisco's OpenH264, downloaded from Cisco (ciscobinary.openh264.org): the software H.264 decoder for a screen with
#     no H.264 in hardware (a Pi 5, a PC without VA-API). Checked against the hashes below. omninput.txt
#     `openh264=no` leaves it out.
#   - From the system's own archive (Raspberry Pi OS or Debian): GStreamer's bad plugins and libav (AirPlay's sound and
#     the fallbacks), Chromium for Cinema, UxPlay for AirPlay, and on a Pi Raspberry Pi's Widevine.
# How it is going goes to /run/omninput/codecs for the resting screen (state=offline|no-internet|downloading|
# installing|failed|done, percent, detail, source). NetworkManager's dispatcher starts it again when a network comes
# up (90-omninput-codecs), so it doesn't wait out a pause.
set -u
RUN=/run/omninput; STATE=$RUN/codecs; LOG=/var/log/omninput-codecs.log
LIB=/var/lib/omninput/openh264
mkdir -p "$RUN" "$LIB"
chown omninput: "$LIB" 2>/dev/null || true

# Cisco's OpenH264 2.6.0 (soname 8, as GStreamer's openh264 plugin in Debian 13 and Raspberry Pi OS links), by the
# machine's architecture: file and SHA-256 of the uncompressed library (checked 2026-12-04).
openh264_file() {
  case "$(dpkg --print-architecture)" in
    amd64) echo "libopenh264-2.6.0-linux64.8.so 2f0cde7c6a6abcf5cae76942894ea42897fa677bce4ed6c91a24dd1b041d5f04" ;;
    arm64) echo "libopenh264-2.6.0-linux-arm64.8.so 12e7b33623667cdab0e575170c147b1b36eadb77d0d2aa7ceb5afd3e58902140" ;;
    # Cisco's 32-bit Arm build is ARMv7: not for a Pi 1 or Zero (ARMv6), which decode H.264 in hardware anyway.
    armhf) [ "$(uname -m)" = armv6l ] || echo "libopenh264-2.6.0-linux-arm.8.so df91866de0e93773019e30a8f2bdee8b15de4abe2bf89a228ae9f064ff1e85bb" ;;
  esac
}

if grep -qs '^Raspberry Pi\|raspberrypi\|raspbian' /etc/os-release /etc/apt/sources.list /etc/apt/sources.list.d/* 2>/dev/null; then
  SOURCE="Raspberry Pi OS"; PACKAGES="gstreamer1.0-plugins-bad gstreamer1.0-libav chromium uxplay libwidevinecdm0"
else
  # A PC also gets castLabs Electron for Cinema (below): unzip to unpack it, and what it runs on.
  SOURCE="Debian"; PACKAGES="gstreamer1.0-plugins-bad gstreamer1.0-libav chromium uxplay unzip libgtk-3-0t64 libnss3 libgbm1 libasound2t64"
fi

# Cinema on a PC (x86_64): castLabs Electron for Content Security, from castLabs' own releases on GitHub, checked
# against the SHA-256 castLabs publishes (SHASUMS256.txt, checked 2026-12-10). It installs Google's Widevine CDM
# itself through the component updater, so protected films play (kiosk/cinema, kiosk/omninput-cinema). A Pi's
# Chromium has Raspberry Pi's Widevine instead. Like the rest, it isn't in the image: it carries Chromium's H.264 and
# AAC decoders.
ECS=/var/lib/omninput/cinema-ecs
ECS_VERSION=45.5.0
ECS_SHA256=e935b347a661ad4f12714fae91bdc63d3be650bc2742d20485114f13a600914f
ecs_wanted() { [ "$SOURCE" = Debian ] && [ "$(dpkg --print-architecture)" = amd64 ]; }
ecs_here() { [ "$(cat "$ECS/.release" 2>/dev/null)" = "$ECS_VERSION $ECS_SHA256" ] && [ -x "$ECS/electron" ]; }
# About 1.2 GB once installed (Chromium most of it), with room to spare for apt's downloads.
NEED_MB=1500

say() {  # say <state> [percent] [detail]
  printf 'state=%s\npercent=%s\ndetail=%s\nsource=%s\nopenh264=%s\n' "$1" "${2:-}" "${3:-}" "$SOURCE" "$(cisco_offer)" \
    > "$STATE.tmp" && mv -f "$STATE.tmp" "$STATE"
}

setting() {  # the value of omninput.txt's <key>, lower case
  for f in /boot/firmware/omninput.txt /boot/efi/omninput.txt; do
    [ -f "$f" ] && sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\([^#[:space:]]*\).*/\1/p" "$f" | tail -n 1 | tr 'A-Z' 'a-z'
  done
}

# Cisco's licence: the person at the screen controls its use. omninput.txt `openh264=no` leaves it out (and removes a
# copy already here); the screen's About switches it off and on (the engine, as the omninput user that owns $LIB,
# sets the library aside and leaves the marker `off`).
cisco_offer() {  # yes, off (switched off at the screen) or no (not for this screen)
  if [ "$(setting openh264)" = no ] || [ -z "$(openh264_file)" ]; then echo no
  elif [ -e "$LIB/off" ]; then echo off
  else echo yes; fi
}

cisco_wanted() {
  [ "$(cisco_offer)" = yes ]
}

cisco_here() {
  set -- $(openh264_file)
  [ -f "$LIB/libopenh264.so.8" ] && [ "$(sha256sum "$LIB/libopenh264.so.8" | cut -d' ' -f1)" = "$2" ]
}

missing_packages() {
  for p in $PACKAGES; do
    dpkg-query -W -f='${Status}\n' "$p" 2>/dev/null | grep -q 'ok installed' || printf '%s ' "$p"
  done
}

# The archive this system installs from, as a web address: its first source, or the first mirror of a mirror list
# (Debian's cloud images use `mirror+file:/etc/apt/mirrors/debian.list`).
archive() {
  u=$(apt-get indextargets --format '$(REPO_URI)' 2>/dev/null | head -n 1)
  case "$u" in
    mirror+file:*) f=${u#mirror+file:}; u=$(grep -m 1 -o 'https\?://[^[:space:]]*' "${f%/}" 2>/dev/null) ;;
    mirror+*) u=${u#mirror+} ;;
  esac
  echo "$u"
}

# Until something changes: a minute, or less when NetworkManager says a network came up (it restarts this service).
pause() { sleep "${1:-60}"; }

while :; do
  [ "$(setting openh264)" = no ] && rm -f "$LIB/libopenh264.so.8" "$LIB/libopenh264.so.8.off"
  need_cisco=""; cisco_wanted && ! cisco_here && need_cisco=1
  missing=$(missing_packages)
  need_ecs=""; ecs_wanted && ! ecs_here && need_ecs=1
  if [ -z "$need_cisco" ] && [ -z "$missing" ] && [ -z "$need_ecs" ]; then
    say done
    exit 0
  fi

  if ! ip route show default 2>/dev/null | grep -q .; then
    # On a network with no way out (an address, no gateway), or on none at all.
    if ip -4 addr show scope global 2>/dev/null | grep -q inet || ip -6 addr show scope global 2>/dev/null | grep -q inet6; then
      say no-internet "" "this network has no way out to the internet (no gateway)"
    else
      say offline
    fi
    pause 30; continue
  fi
  url=$(archive); host=$(echo "$url" | sed -E 's#^[a-z]+://([^/:]+).*#\1#')
  if ! curl -fsS -o /dev/null --max-time 20 "$url" 2>/dev/null; then
    if ! getent hosts "$host" >/dev/null 2>&1; then
      say no-internet "" "names on the internet don't resolve on this network"
    else
      say no-internet "" "$host didn't answer"
    fi
    pause 30; continue
  fi

  if [ -n "$need_cisco" ]; then
    set -- $(openh264_file)
    say downloading 0
    tmp=$(mktemp -d)
    if curl -fsS --max-time 120 -o "$tmp/l.bz2" "http://ciscobinary.openh264.org/$1.bz2" && bunzip2 -f "$tmp/l.bz2" \
       && [ "$(sha256sum "$tmp/l" | cut -d' ' -f1)" = "$2" ]; then
      install -m 644 -o omninput -g omninput "$tmp/l" "$LIB/libopenh264.so.8"
      # GStreamer remembers a plugin that failed to load (OpenH264's, until now) and doesn't try it again until its
      # registry is made afresh.
      rm -f /var/lib/omninput/.cache/gstreamer-1.0/registry.*.bin
      echo "$(date -Is) Cisco's OpenH264 2.6.0 from ciscobinary.openh264.org" >> "$LOG"
    else
      rm -rf "$tmp"
      say failed "" "Cisco's OpenH264 didn't download whole from ciscobinary.openh264.org"
      pause 60; continue
    fi
    rm -rf "$tmp"
  fi

  if [ -n "$missing" ]; then
    free=$(df -Pm / | awk 'NR==2 {print $4}')
    if [ "${free:-0}" -lt "$NEED_MB" ]; then
      say failed "" "not enough space on this screen's card or disk (${free} MB free, about ${NEED_MB} MB needed)"
      pause 60; continue
    fi
    say downloading 0
    echo "$(date -Is) installing from $SOURCE: $missing" >> "$LOG"
    if ! apt-get -q -o DPkg::Lock::Timeout=600 update >> "$LOG" 2>&1; then
      say failed "" "$SOURCE's package lists didn't download"
      pause 60; continue
    fi
    # apt's progress on file descriptor 3: dlstatus (downloading) and pmstatus (installing) lines.
    status=$(mktemp)
    { DEBIAN_FRONTEND=noninteractive apt-get -y -q -o DPkg::Lock::Timeout=600 -o APT::Status-Fd=3 \
        -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
        install --no-install-recommends $missing 3>&1 >> "$LOG" 2>&1; echo "exit=$?" > "$status"; } \
      | while IFS=: read -r kind _ pct _; do
          case "$kind" in
            dlstatus) say downloading "${pct%%.*}" ;;
            pmstatus) say installing "${pct%%.*}" ;;
          esac
        done
    if ! grep -q '^exit=0$' "$status"; then
      rm -f "$status"
      why=$(grep '^E: ' "$LOG" | tail -n 1 | sed 's/^E: //; s/[.]$//')
      say failed "" "${why:-$SOURCE's packages didn't install}"
      pause 60; continue
    fi
    rm -f "$status"
    # The screen may have scanned its plugins while apt was half-way (libav before libblas was configured): those
    # failures are remembered in the registry, so it is made afresh now that everything is in place.
    rm -f /var/lib/omninput/.cache/gstreamer-1.0/registry.*.bin
  fi

  # After the packages: it unpacks with unzip, which comes with them.
  if [ -n "$need_ecs" ]; then
    say downloading 0
    tmp=$(mktemp -d -p /var/tmp)
    zip="https://github.com/castlabs/electron-releases/releases/download/v$ECS_VERSION%2Bwvcus/electron-v$ECS_VERSION%2Bwvcus-linux-x64.zip"
    if curl -fsSL --max-time 900 -o "$tmp/ecs.zip" "$zip" && [ "$(sha256sum "$tmp/ecs.zip" | cut -d' ' -f1)" = "$ECS_SHA256" ] \
       && mkdir -p "$tmp/x" && unzip -q "$tmp/ecs.zip" -d "$tmp/x"; then
      # Chromium's sandbox helper must be setuid root, or Electron won't start.
      chown root:root "$tmp/x/chrome-sandbox" && chmod 4755 "$tmp/x/chrome-sandbox"
      echo "$ECS_VERSION $ECS_SHA256" > "$tmp/x/.release"
      rm -rf "$ECS.old"; [ -d "$ECS" ] && mv "$ECS" "$ECS.old"
      mv "$tmp/x" "$ECS" && rm -rf "$ECS.old"
      echo "$(date -Is) castLabs Electron $ECS_VERSION+wvcus from github.com/castlabs/electron-releases" >> "$LOG"
    else
      rm -rf "$tmp"
      say failed "" "castLabs Electron (Cinema's browser) didn't download whole from GitHub"
      pause 60; continue
    fi
    rm -rf "$tmp"
  fi
done
