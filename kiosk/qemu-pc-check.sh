#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# Boots a test copy of a PC kiosk image (build-kiosk.sh pc) in QEMU and checks its network and video players
# (kiosk/README.md); the image itself is not changed.
#
#   kiosk/qemu-pc-check.sh offline|nointernet|internet|wifi IMAGE [SECONDS]
#
# offline     no network card: the resting screen says to plug in a cable.
# nointernet  a network with no way out (QEMU's restrict=on): it says the internet isn't reachable.
# internet    QEMU's user network: the video players are fetched (Cisco's OpenH264 and the archive's packages) and
#             the note goes; waits until /run/omninput/codecs says done (or SECONDS).
# wifi        no cable; two simulated Wi-Fi radios (mac80211_hwsim), one an access point "KioskTest" (WPA2, hostapd
#             and dnsmasq, added to the test copy only): the screen's own settings join it, driven by key presses
#             through QEMU's monitor (Menu, OK on Network, down to the network, the password typed, Enter).
# Each takes screendumps (screen-*.ppm) and prints a report from the serial console.
#
# Runs on a Linux host with sudo, qemu-system-x86, systemd-nspawn, socat. Work files go to $QEMU_WORK (default
# ~/work/qemu-pc-<case>).
set -euo pipefail
export PATH=$PATH:/usr/sbin:/sbin
mode=${1:?offline, nointernet, internet or wifi}; img=$(realpath "${2:?the image}"); secs=${3:-3600}
w=${QEMU_WORK:-$HOME/work/qemu-pc-$mode}
sudo rm -rf "$w"; mkdir -p "$w"
cp --sparse=always "$img" "$w/disk.img"
dev=$(sudo losetup -Pf --show "$w/disk.img"); mnt=$w/mnt; mkdir -p "$mnt"
sudo mount "${dev}p1" "$mnt"
# The report: what the network and the video players say, the engine's lines, what's installed.
report='echo ==REPORT-BEGIN==; cat /run/omninput/codecs; echo; systemctl is-active omninput-kiosk omninput-codecs omninput-network NetworkManager;
  nmcli -t device; nmcli -t -f CONNECTIVITY general; journalctl -b --no-pager -o cat -u omninput-kiosk | grep -E "\[Display\]" | tail -n 25;
  journalctl -b --no-pager -o cat -u omninput-codecs | tail -n 8; ip route; ps -eo pid,args | grep -E "[c]odecs|[c]url|[s]leep|[a]pt-get"; tail -n 5 /var/log/omninput-codecs.log 2>/dev/null;
  dpkg-query -W -f="\${Package} \${Status}\n" chromium gstreamer1.0-libav gstreamer1.0-plugins-bad uxplay 2>/dev/null;
  sha256sum /var/lib/omninput/openh264/libopenh264.so.8 2>&1;
  /usr/local/bin/qemu-decode;
  [ -f /var/log/qemu-keys.log ] && { grep -c "EV_KEY.*value 1" /var/log/qemu-keys.log; grep "EV_KEY.*value 1" /var/log/qemu-keys.log | head -n 4; };
  su -s /bin/sh omninput -c "test -r /dev/input/by-path/platform-i8042-serio-0-event-kbd && echo omninput-can-read-keyboard";
  journalctl -b --no-pager -o cat -u omninput-kiosk | grep -iE "key|input|wi-fi" | tail -n 8;
  echo ==REPORT-END=='
case "$mode" in
  internet) wait='for i in $(seq 1 600); do grep -q "^state=done" /run/omninput/codecs 2>/dev/null && break; sleep 10; done; sleep 20' ;;
  wifi) wait='sleep 600' ;;
  *) wait='sleep 150' ;;
esac
sudo tee "$mnt/usr/local/bin/qemu-report" >/dev/null <<EOF
#!/bin/sh
exec >/dev/ttyS0 2>&1
echo ==UP==
$wait
$report
sleep 5
systemctl poweroff
EOF
sudo chmod 755 "$mnt/usr/local/bin/qemu-report"
# Cisco's OpenH264 at work, as the engine's user with the kiosk service's settings (a fresh registry): which library
# the plugin loads, an encode and decode through it, and the decoder decodebin picks for H.264.
sudo tee "$mnt/usr/local/bin/qemu-decode" >/dev/null <<'EOF'
#!/bin/sh
su -s /bin/sh omninput -c '
  export GST_PLUGIN_PATH=/usr/lib/omninput/gstreamer-1.0 LD_LIBRARY_PATH=/var/lib/omninput/openh264 GST_REGISTRY=/tmp/qemu-registry.bin
  export $(sed -n "s/^Environment=\(GST_PLUGIN_FEATURE_RANK=.*\)/\1/p" /etc/systemd/system/omninput-kiosk.service)
  plugin=$(gst-inspect-1.0 openh264dec 2>/dev/null | sed -n "s/^ *Filename *//p")
  echo "openh264dec: ${plugin:-none}"; [ -n "$plugin" ] && ldd "$plugin" | grep openh264
  gst-launch-1.0 videotestsrc num-buffers=30 ! video/x-raw,width=320,height=240 ! openh264enc ! h264parse ! openh264dec ! fakesink >/dev/null 2>&1 && echo "Cisco OpenH264: encoded and decoded 30 frames"
  gst-launch-1.0 -v videotestsrc num-buffers=30 ! video/x-raw,width=320,height=240 ! openh264enc ! h264parse ! decodebin ! fakesink 2>&1 | grep -oE "Gst(Openh264Dec|AvDec[A-Za-z0-9_]*|VaH264Dec)" | sort -u | sed "s/^/decodebin chose: /"'
EOF
sudo chmod 755 "$mnt/usr/local/bin/qemu-decode"
printf '[Unit]\nAfter=omninput-kiosk.service\n[Service]\nType=simple\nExecStart=/usr/local/bin/qemu-report\n[Install]\nWantedBy=multi-user.target\n' \
  | sudo tee "$mnt/etc/systemd/system/qemu-report.service" >/dev/null
sudo ln -sf /etc/systemd/system/qemu-report.service "$mnt/etc/systemd/system/multi-user.target.wants/qemu-report.service"
# The console's login prompt would take the serial port the report is written to.
sudo ln -sf /dev/null "$mnt/etc/systemd/system/serial-getty@ttyS0.service"
if [ "$mode" = wifi ]; then
  # The access point, in the test copy only: hwsim's second radio, which NetworkManager leaves alone.
  sudo systemd-nspawn -q -M "qemu-pc-$$" -D "$mnt" --resolv-conf=replace-uplink --pipe /bin/bash -c \
    'DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends hostapd dnsmasq-base evtest >/dev/null'
  sudo tee "$mnt/etc/hostapd/kiosktest.conf" >/dev/null <<'EOF'
interface=wlan1
driver=nl80211
ssid=KioskTest
hw_mode=g
channel=6
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=Bananas-42
EOF
  printf '[keyfile]\nunmanaged-devices=interface-name:wlan1\n' | sudo tee "$mnt/etc/NetworkManager/conf.d/90-qemu-ap.conf" >/dev/null
  sudo tee "$mnt/usr/local/bin/qemu-ap" >/dev/null <<'EOF'
#!/bin/sh
modprobe mac80211_hwsim radios=2
sleep 3
ip addr add 10.42.9.1/24 dev wlan1; ip link set wlan1 up
# The keyboard's events as the kernel gives them (the report says whether the presses arrived).
(evtest /dev/input/by-path/platform-i8042-serio-0-event-kbd > /var/log/qemu-keys.log 2>&1 &)
dnsmasq --interface=wlan1 --bind-interfaces --dhcp-range=10.42.9.10,10.42.9.50,12h --no-resolv --pid-file=/run/qemu-dnsmasq.pid
exec hostapd /etc/hostapd/kiosktest.conf
EOF
  sudo chmod 755 "$mnt/usr/local/bin/qemu-ap"
  printf '[Unit]\nBefore=NetworkManager.service\n[Service]\nExecStart=/usr/local/bin/qemu-ap\n[Install]\nWantedBy=multi-user.target\n' \
    | sudo tee "$mnt/etc/systemd/system/qemu-ap.service" >/dev/null
  sudo ln -sf /etc/systemd/system/qemu-ap.service "$mnt/etc/systemd/system/multi-user.target.wants/qemu-ap.service"
fi
sudo umount -R "$mnt"; sudo losetup -d "$dev"
cd "$w"
case "$mode" in
  offline|wifi) net=(-nic none) ;;
  nointernet) net=(-nic user,model=virtio-net-pci,restrict=on) ;;
  internet) net=(-nic user,model=virtio-net-pci) ;;
esac
mon() { printf '%s\n' "$1" | socat - UNIX-CONNECT:mon.sock >/dev/null 2>&1 || true; }
shot() { mon "screendump screen-$1.ppm"; }
key() { mon "sendkey $1"; sleep "${2:-2}"; }
( until grep -q '==UP==' serial.log 2>/dev/null; do sleep 2; done
  sleep 90; shot resting
  if [ "$mode" = wifi ]; then
    key compose 4; shot menu     # QEMU's "menu" has no PS/2 scancode; "compose" is the Menu key (KEY_COMPOSE)
    key ret 15; shot networks          # Network: looks for networks
    # The networks: KioskTest is the only one (wlan1's own isn't listed to itself); first line, OK.
    key ret 4; shot password
    for k in shift-b a n a n a s minus 4 2; do key "$k" 2; done
    shot typed
    key ret 40; shot joined
    key esc 3; key esc 3; sleep 30; shot after
  fi
  until grep -q '==REPORT-BEGIN==' serial.log 2>/dev/null; do sleep 5; done; shot report ) &
accel=tcg; [ -w /dev/kvm ] && accel=kvm
timeout "$secs" qemu-system-x86_64 -machine q35,accel=$accel -cpu max -smp 4 -m 3072 \
  -drive file=disk.img,format=raw,if=virtio -device virtio-vga "${net[@]}" \
  -display none -serial file:serial.log -monitor unix:mon.sock,server,nowait || true
wait || true
echo "== $w/serial.log"
sed -n '/==REPORT-BEGIN==/,/==REPORT-END==/p' serial.log
ls "$w"/screen-*.ppm 2>/dev/null
