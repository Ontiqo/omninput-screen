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
# Room for Omninput, GStreamer, PulseAudio and Chromium (Cinema).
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
sudo install -Dm755 "$here/omninput-protected-films.sh" "$mnt/usr/lib/omninput/omninput-protected-films.sh"
sudo install -m644 "$here/omninput-protected-films.service" "$mnt/etc/systemd/system/omninput-protected-films.service"
boot=$mnt/boot/firmware; [ "$kind" = pc ] && boot=$mnt/boot/efi
[ -d "$boot" ] && sudo install -m644 "$here/omninput.txt" "$boot/omninput.txt"
echo "== installing Omninput and GStreamer in the image"
sudo systemd-nspawn -q -D "$mnt" --resolv-conf=replace-uplink --pipe --setenv=KIND="$kind" /bin/bash -euc '
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends /var/tmp/omninput.deb \
    gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-plugins-bad gstreamer1.0-libav gstreamer1.0-x \
    pulseaudio libpulse0 \
    cage seatd xwayland chromium curl ca-certificates \
    >/dev/null
  # AirPlay, when turned on in omninput.txt (off by default): UxPlay, announced through Avahi.
  apt-get install -y -qq --no-install-recommends uxplay avahi-daemon >/dev/null 2>&1 || true
  # Cinema plays protected titles in Chromium; on the Pi its Widevine comes from the Raspberry Pi archive (armhf and
  # arm64 alike), so a Pi image is not made without it. A PC has none (protected_films, omninput.txt).
  case "$KIND" in
    pi*) apt-get install -y -qq --no-install-recommends libwidevinecdm0 >/dev/null ;;
    *) apt-get install -y -qq --no-install-recommends libwidevinecdm0 >/dev/null 2>&1 || true ;;
  esac
  systemctl enable seatd.service >/dev/null 2>&1 || true
  # The resting screen and every picture come from the casting helper beside the engine: without it the screen
  # would stay black with nothing to say why, so no image is made without it.
  helper=$(dpkg -L omninput | grep -m1 -E "/omninput-cast$" || true)
  [ -n "$helper" ] && [ -x "$helper" ] || { echo "the omninput package has no casting helper (omninput-cast): no kiosk image" >&2; exit 1; }
  gst-inspect-1.0 compositor >/dev/null && gst-inspect-1.0 h264parse >/dev/null || { echo "GStreamer lacks what the resting screen draws with" >&2; exit 1; }
  # A Pi decodes a cast in hardware through V4L2: v4l2h264dec (video4linux2, Pi 1 to 4: the firmware decoder) and
  # the stateless v4l2slh265dec (v4l2codecs, HEVC on Pi 4 and 5). Their elements appear only where the device is
  # (on the board), so here the plugins are checked; libav decodes what a board has no decoder for (H.264 on a Pi 5).
  case "$KIND" in pi*)
    for p in video4linux2 v4l2codecs libav kms; do
      gst-inspect-1.0 "$p" >/dev/null 2>&1 || { echo "GStreamer has no $p plugin for the Pi" >&2; exit 1; }
    done
    command -v cage >/dev/null && { command -v chromium >/dev/null || command -v chromium-browser >/dev/null; }       || { echo "no cage or Chromium for Cinema" >&2; exit 1; } ;;
  esac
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
  # Updates by themselves (nobody sits at a kiosk): Omninput from its repository and the system security fixes,
  # installed in the night; it restarts at 03:30 when an update needs it.
  apt-get install -y -qq --no-install-recommends unattended-upgrades >/dev/null 2>&1 || true
  printf "%s\n" "Unattended-Upgrade::Origins-Pattern { \"origin=Ontiqo\"; \"origin=Omninput\"; \"origin=Debian,codename=\${distro_codename}-security\"; \"origin=Raspberry Pi Foundation\"; \"origin=Raspbian\"; };" \
    "Unattended-Upgrade::Automatic-Reboot \"true\";" "Unattended-Upgrade::Automatic-Reboot-Time \"03:30\";" > /etc/apt/apt.conf.d/51omninput-kiosk
  printf "%s\n" "APT::Periodic::Update-Package-Lists \"1\";" "APT::Periodic::Unattended-Upgrade \"1\";" > /etc/apt/apt.conf.d/20auto-upgrades
  rm -f /var/tmp/omninput.deb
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
