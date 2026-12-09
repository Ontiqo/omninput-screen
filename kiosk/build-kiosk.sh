#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# Builds a kiosk image (kiosk/README.md): Omninput as a screen of its own, which shows other computers' screens.
#
#   kiosk/build-kiosk.sh pi|pi64|pc OMNINPUT.deb OUT.img [--xz]
#
#   pi    Raspberry Pi OS Lite, 32-bit (armhf), from downloads.raspberrypi.com, with omninput_<version>_armhf.deb: one
#         card for every Raspberry Pi (Pi 1, Zero, Zero 2 W, Pi 2, 3, 4, 5; the firmware picks the kernel, the
#         userland is ARMv6). Write it with Raspberry Pi Imager, whose settings give it its name, Wi-Fi and user.
#   pi64  Raspberry Pi OS Lite, 64-bit (arm64), with omninput_<version>_arm64.deb: Pi 3, Zero 2 W, 4 and 5 only.
#         Kept for the Pi 5, which has no H.264 decoder in hardware: a cast's picture is decoded by the CPU there,
#         and 64-bit code (NEON throughout) does that faster than the 32-bit userland.
#   pc    Debian 13 (amd64), from Debian's cloud images (nocloud, BIOS and UEFI): any PC, or a virtual machine.
#
# Runs on a Linux host with sudo, curl, sfdisk, e2fsprogs, binutils (ar), qemu-img and systemd-nspawn (and
# qemu-user-static's binfmt: arm for pi, aarch64 for pi64): it grows the image, installs the .deb and GStreamer inside it, adds the omninput user and the
# omninput-kiosk service, and leaves the rest of the system as the distribution made it. Downloads are cached in
# $KIOSK_CACHE (default ~/work/kiosk-cache).
#
# No video codec goes into an image (kiosk/README.md, "Video players"): the screen fetches them the first time it
# reaches the internet (omninput-codecs.sh). The build stops if any package or library that carries one got in.
set -euo pipefail
kind=${1:?pi, pi64 or pc}; deb=$(realpath "${2:?the omninput .deb}"); out=${3:?the image to write}
here=$(cd "$(dirname "$0")" && pwd)
cache=${KIOSK_CACHE:-$HOME/work/kiosk-cache}
mkdir -p "$cache"

case "$kind" in
  pi) url=https://downloads.raspberrypi.com/raspios_lite_armhf_latest; file=$cache/raspios-lite-armhf.img.xz; root_part=2; arch=armhf ;;
  pi64) url=https://downloads.raspberrypi.com/raspios_lite_arm64_latest; file=$cache/raspios-lite-arm64.img.xz; root_part=2; arch=arm64 ;;
  # Debian 13 (as Pi OS trixie): cage 0.2 on wlroots 0.18 runs the Cinema browser where 12's cage 0.1.4 did not.
  pc) url=https://cloud.debian.org/images/cloud/trixie/latest/debian-13-nocloud-amd64.qcow2; file=$cache/debian-13-nocloud-amd64.qcow2; root_part=1; arch=amd64 ;;
  *) echo "pi, pi64 or pc" >&2; exit 2 ;;
esac
# The package must be the image's architecture (an arm64 engine doesn't start on a 32-bit Pi OS).
deb_arch=$(ar p "$deb" control.tar.gz | tar -xzO ./control | sed -n 's/^Architecture: //p')
[ "$deb_arch" = "$arch" ] || { echo "$kind takes omninput_<version>_$arch.deb, not $deb_arch" >&2; exit 2; }
if [ ! -s "$file" ]; then
  echo "== downloading $url"
  # Resumes a broken download (the images are hundreds of megabytes).
  curl -fsSL --retry 5 --retry-all-errors -C - -o "$file.part" "$url"
  mv "$file.part" "$file"
fi

echo "== $out"
case "$file" in
  *.xz) xz -dc "$file" > "$out" ;;
  *.qcow2) qemu-img convert -f qcow2 -O raw "$file" "$out" ;;
  *) cp "$file" "$out" ;;
esac
# Room for Omninput, GStreamer and PulseAudio, and for the video players and Chromium (Cinema) fetched later.
truncate -s +2560M "$out"
[ "$kind" = pc ] && sfdisk -q --relocate gpt-bak-std "$out"
echo ", +" | sfdisk -q -N "$root_part" --no-reread "$out"

dev=$(sudo losetup -Pf --show "$out")
mnt=$(mktemp -d)
cleanup() {
  sudo umount -R "$mnt" 2>/dev/null || true
  sudo losetup -d "$dev" 2>/dev/null || true
  rmdir "$mnt" 2>/dev/null || true
}
trap cleanup EXIT
sudo e2fsck -pf "${dev}p$root_part" >/dev/null || true
sudo resize2fs -f "${dev}p$root_part" >/dev/null
sudo mount "${dev}p$root_part" "$mnt"
case "$kind" in pi*) sudo mount "${dev}p1" "$mnt/boot/firmware" ;; esac
# The PC image's EFI partition (FAT, editable from any computer) holds omninput.txt, as the Pi's boot partition does.
if [ "$kind" = pc ] && [ -e "${dev}p15" ]; then sudo mkdir -p "$mnt/boot/efi" && sudo mount "${dev}p15" "$mnt/boot/efi"; fi

# Not /tmp: systemd-nspawn mounts its own there.
sudo install -m644 "$deb" "$mnt/var/tmp/omninput.deb"
sudo install -m644 "$here/omninput-kiosk.service" "$mnt/etc/systemd/system/omninput-kiosk.service"
sudo install -m644 "$here/omninput-sound.service" "$mnt/etc/systemd/system/omninput-sound.service"
# Protected films (opt-in, omninput.txt): Google Chrome from Google on a PC, at first boot with a network.
# Cinema on a PC: the app for castLabs Electron (fetched with the video players), with Google's Widevine.
if [ "$kind" = pc ]; then
  sudo install -Dm644 "$here/cinema/main.js" "$mnt/usr/lib/omninput/cinema/main.js"
  sudo install -Dm644 "$here/cinema/package.json" "$mnt/usr/lib/omninput/cinema/package.json"
  sudo install -Dm755 "$here/omninput-cinema" "$mnt/usr/lib/omninput/omninput-cinema"
fi
sudo install -Dm755 "$here/omninput-protected-films.sh" "$mnt/usr/lib/omninput/omninput-protected-films.sh"
sudo install -m644 "$here/omninput-protected-films.service" "$mnt/etc/systemd/system/omninput-protected-films.service"
# The video players, fetched once the screen is on the internet; and its network from omninput.txt or its settings.
sudo install -Dm755 "$here/omninput-codecs.sh" "$mnt/usr/lib/omninput/omninput-codecs.sh"
sudo install -m644 "$here/omninput-codecs.service" "$mnt/etc/systemd/system/omninput-codecs.service"
sudo install -Dm755 "$here/90-omninput-codecs" "$mnt/etc/NetworkManager/dispatcher.d/90-omninput-codecs"
sudo install -Dm755 "$here/omninput-network.sh" "$mnt/usr/lib/omninput/omninput-network.sh"
sudo install -m644 "$here/omninput-network.service" "$mnt/etc/systemd/system/omninput-network.service"
sudo install -Dm644 "$here/50-omninput-kiosk.rules" "$mnt/etc/polkit-1/rules.d/50-omninput-kiosk.rules"
# Cisco's licence for its OpenH264 binary, which the screen downloads from Cisco (omninput-codecs.sh).
sudo install -Dm644 "$here/OPENH264-BINARY-LICENSE.txt" "$mnt/usr/share/doc/omninput-kiosk/OPENH264-BINARY-LICENSE.txt"
boot=$mnt/boot/firmware; [ "$kind" = pc ] && boot=$mnt/boot/efi
[ -d "$boot" ] && sudo install -m644 "$here/omninput.txt" "$boot/omninput.txt"
echo "== installing Omninput and GStreamer in the image"
sudo systemd-nspawn -q -M "omninput-kiosk-$$" -D "$mnt" --resolv-conf=replace-uplink --pipe --setenv=KIND="$kind" /bin/bash -euc '
  export DEBIAN_FRONTEND=noninteractive
  # A PC needs Debian'"'"'s firmware component for Wi-Fi adapters.
  if [ "$KIND" = pc ] && [ -f /etc/apt/sources.list.d/debian.sources ]; then
    sed -i "/^Components:/{/non-free-firmware/!s/\$/ non-free-firmware/}" /etc/apt/sources.list.d/debian.sources
  fi
  apt-get update -qq
  # PulseAudio depends on libasound2-plugins only for ALSA programs to reach it (none on a kiosk), and that package
  # brings libavcodec with H.264 and HEVC encoders: a small package of ours stands in for it.
  mkdir -p /var/tmp/no-alsa-plugins/DEBIAN
  printf "%s\n" "Package: omninput-kiosk-sound" "Version: 1" "Architecture: all" "Maintainer: Ontiqo <hello@ontiqo.com>" \
    "Provides: libasound2-plugins" "Description: Omninput kiosk: PulseAudio without ALSA'"'"'s plugins" \
    " A kiosk image'"'"'s sound needs only PulseAudio; this stands in for libasound2-plugins (which brings libavcodec)." \
    > /var/tmp/no-alsa-plugins/DEBIAN/control
  dpkg-deb --root-owner-group -b /var/tmp/no-alsa-plugins /var/tmp/omninput-kiosk-sound.deb >/dev/null
  rm -rf /var/tmp/no-alsa-plugins
  apt-get install -y -qq --no-install-recommends /var/tmp/omninput-kiosk-sound.deb /var/tmp/omninput.deb \
    gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-x libgstreamer-plugins-bad1.0-0 \
    pulseaudio libpulse0 cage seatd xwayland curl ca-certificates bzip2 iproute2 rfkill iw \
    network-manager wpasupplicant avahi-daemon \
    >/dev/null
  rm -f /var/tmp/omninput-kiosk-sound.deb
  if [ "$KIND" = pc ]; then
    apt-get install -y -qq --no-install-recommends wireless-regdb firmware-iwlwifi firmware-realtek firmware-atheros \
      firmware-brcm80211 firmware-mediatek firmware-misc-nonfree >/dev/null
    # NetworkManager runs every network (the cable too), so the settings and the codecs'"'"' fetcher see one place.
    systemctl disable systemd-networkd.service systemd-networkd-wait-online.service >/dev/null 2>&1 || true
    printf "auto lo\niface lo inet loopback\n" > /etc/network/interfaces 2>/dev/null || true
    rm -f /etc/network/interfaces.d/* 2>/dev/null || true
    # Debian'"'"'s cloud image hands its network card to systemd-networkd through netplan, which NetworkManager then
    # leaves alone ("unmanaged"): netplan renders through NetworkManager instead.
    if [ -d /etc/netplan ]; then
      rm -f /etc/netplan/*.yaml
      printf "network:\n  version: 2\n  renderer: NetworkManager\n" > /etc/netplan/01-omninput.yaml
      chmod 600 /etc/netplan/01-omninput.yaml
    fi
  fi
  systemctl enable NetworkManager.service >/dev/null 2>&1 || true
  # The parts of GStreamer'"'"'s bad plugins a screen needs, without a codec: kmssink, the H.264/HEVC/AV1 parsers, the
  # V4L2 and VA-API hardware decoders, shared memory, and OpenH264'"'"'s plugin (Cisco'"'"'s library comes later). The
  # package itself (which brings libde265, libx265, faad2, Debian'"'"'s OpenH264 and more) is fetched with the rest.
  cd /var/tmp && apt-get download -qq gstreamer1.0-plugins-bad >/dev/null && mkdir bad && dpkg-deb -x gstreamer1.0-plugins-bad_*.deb bad
  mkdir -p /usr/lib/omninput/gstreamer-1.0
  for p in kms videoparsersbad v4l2codecs va shm openh264; do
    find bad -name "libgst$p.so" -exec install -m644 {} /usr/lib/omninput/gstreamer-1.0/ \;
  done
  rm -rf bad gstreamer1.0-plugins-bad_*.deb; cd /
  export GST_PLUGIN_PATH=/usr/lib/omninput/gstreamer-1.0
  systemctl enable seatd.service >/dev/null 2>&1 || true
  # The resting screen and every picture come from the casting helper beside the engine: without it the screen
  # would stay black with nothing to say why, so no image is made without it.
  helper=$(dpkg -L omninput | grep -m1 -E "/omninput-cast$" || true)
  [ -n "$helper" ] && [ -x "$helper" ] || { echo "the omninput package has no casting helper (omninput-cast): no kiosk image" >&2; exit 1; }
  gst-inspect-1.0 compositor >/dev/null && gst-inspect-1.0 h264parse >/dev/null && gst-inspect-1.0 kmssink >/dev/null \
    || { echo "GStreamer lacks what the resting screen draws with" >&2; exit 1; }
  # A Pi decodes a cast in hardware through V4L2: v4l2h264dec (video4linux2, Pi 1 to 4: the firmware decoder) and
  # the stateless v4l2slh265dec (v4l2codecs, HEVC on Pi 4 and 5). Their elements appear only where the device is
  # (on the board), so here the plugins are checked.
  case "$KIND" in pi*)
    for p in video4linux2 v4l2codecs kms; do
      gst-inspect-1.0 "$p" >/dev/null 2>&1 || { echo "GStreamer has no $p plugin for the Pi" >&2; exit 1; }
    done ;;
  esac
  # No video codec in the image (they come with omninput-codecs.sh): no package that carries one, and no library.
  carriers=$(dpkg-query -W -f="\${Package}\n" | grep -E "^(libavcodec|libavformat|libavfilter|libx264|libx265|libopenh264|libde265|libvvdec|libvvenc|libfaad|libvo-aacenc|libfdk-aac|libmpeg2|libxvidcore|libdca|libkvazaar|libsvthevc|chromium|gstreamer1.0-libav|gstreamer1.0-plugins-bad$|gstreamer1.0-plugins-ugly|uxplay|ffmpeg|vlc)" || true)
  [ -z "$carriers" ] || { echo "a video codec got into the image: $carriers" >&2; exit 1; }
  libs=$(find / -xdev \( -name "libavcodec.so*" -o -name "libx264.so*" -o -name "libx265.so*" -o -name "libopenh264.so*" -o -name "libde265.so*" -o -name "libfaad*.so*" -o -name "libvvdec.so*" \) 2>/dev/null | head -n 5)
  [ -z "$libs" ] || { echo "a video codec library is in the image: $libs" >&2; exit 1; }
  # No login on the screen'"'"'s text consoles: the resting screen redraws through them, and a keyboard typing into
  # the settings (a Wi-Fi password) would otherwise type into a login prompt too.
  systemctl mask getty@tty1.service autovt@.service >/dev/null 2>&1 || true
  mkdir -p /etc/systemd/logind.conf.d
  printf "[Login]\nNAutoVTs=0\nReserveVT=0\n" > /etc/systemd/logind.conf.d/50-omninput-kiosk.conf
  # Nor the kernel'"'"'s messages (errors only reach the console).
  printf "kernel.printk = 3 4 1 3\n" > /etc/sysctl.d/50-omninput-kiosk.conf
  # Nobody answers questions at a kiosk: no first-boot setup on the console (Debian 13 asks for a root password).
  systemctl mask systemd-firstboot.service >/dev/null 2>&1 || true
  # The engine runs as its own user, which may use the display, the input devices and the sound.
  groups=$(for g in video render input audio pulse-access; do getent group $g >/dev/null && printf "%s," $g; done)
  id omninput >/dev/null 2>&1 || useradd -r -m -d /var/lib/omninput -s /usr/sbin/nologin -G "${groups%,}" omninput
  # Sound: one PulseAudio for the whole box (system mode: a kiosk has nobody signed in to run their own).
  systemctl --global disable pulseaudio.service pulseaudio.socket >/dev/null 2>&1 || true
  systemctl enable omninput-sound.service >/dev/null 2>&1
  systemctl enable omninput-kiosk.service >/dev/null 2>&1
  systemctl enable omninput-protected-films.service >/dev/null 2>&1
  systemctl enable omninput-codecs.service omninput-network.service >/dev/null 2>&1
  # Updates by themselves (nobody sits at a kiosk): Omninput from its repository and the system security fixes,
  # installed in the night; it restarts at 03:30 when an update needs it.
  apt-get install -y -qq --no-install-recommends unattended-upgrades >/dev/null 2>&1 || true
  printf "%s\n" "Unattended-Upgrade::Origins-Pattern { \"origin=Ontiqo\"; \"origin=Omninput\"; \"origin=Debian,codename=\${distro_codename}-security\"; \"origin=Raspberry Pi Foundation\"; \"origin=Raspbian\"; };" \
    "Unattended-Upgrade::Automatic-Reboot \"true\";" "Unattended-Upgrade::Automatic-Reboot-Time \"03:30\";" > /etc/apt/apt.conf.d/51omninput-kiosk
  printf "%s\n" "APT::Periodic::Update-Package-Lists \"1\";" "APT::Periodic::Unattended-Upgrade \"1\";" > /etc/apt/apt.conf.d/20auto-upgrades
  rm -f /var/tmp/omninput.deb
  # GStreamer'"'"'s registries from the checks above remember OpenH264'"'"'s plugin failing (no library yet): none stay.
  rm -rf /root/.cache/gstreamer-1.0 /var/lib/omninput/.cache/gstreamer-1.0
  apt-get clean
'
if [ "$kind" = pc ]; then
  # A name to find it by until it is renamed (Omninput, Computers); the console asks for a login, which nobody needs.
  echo omninput-screen | sudo tee "$mnt/etc/hostname" >/dev/null
fi
cleanup
trap - EXIT
if [ "${4:-}" = --xz ]; then
  xz -T0 -f "$out"
  out=$out.xz
fi
echo "built $out ($(du -h "$out" | cut -f1))"
