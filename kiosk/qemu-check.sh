#!/usr/bin/env bash
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# Boots a test copy of a 32-bit Pi kiosk image (build-kiosk.sh pi) in QEMU, without a board, and prints the engine's
# journal and what runs, written to the serial console by a test-only unit; the image itself is not changed.
#
#   kiosk/qemu-check.sh virt|raspi2b IMAGE [SECONDS]
#
# virt     QEMU's virt machine (Cortex-A15) with Debian's armmp kernel installed into the copy, and virtio-gpu as the
#          display, so kmssink has a card: the resting screen is drawn and a screendump taken (screen.ppm). Pi OS's
#          own kernels don't run there, and QEMU's raspi machines have no GPU that DRM drives.
# raspi2b  The image's own Pi 2 kernel (kernel7.img) and device tree on QEMU's Pi 2 (BCM2836). As of QEMU 10.0 and
#          Pi OS kernel 6.18 the kernel boots, but the emulated watchdog resets the machine (hence the driver is kept
#          out) and the emulated SD card returns bad blocks, so the userland doesn't come up there.
#
# QEMU_WAIT_CODECS=<seconds> waits that long at most for the video players to be fetched (omninput-codecs.sh) before
# the report, which says how far they got.
#
# Runs on a Linux host with sudo, qemu-system-arm, qemu-user-static's arm binfmt, systemd-nspawn, socat and curl.
# Downloads Debian's armmp kernel package into $KIOSK_CACHE/qemu-armmp (default ~/work/kiosk-cache). Work files go
# to $QEMU_WORK (default ~/work/qemu-<machine>).
set -euo pipefail
export PATH=$PATH:/usr/sbin:/sbin
mode=${1:?virt or raspi2b}; img=$(realpath "${2:?the image}"); secs=${3:-2400}
cache=${KIOSK_CACHE:-$HOME/work/kiosk-cache}
w=${QEMU_WORK:-$HOME/work/qemu-$mode}
sudo rm -rf "$w"; mkdir -p "$w"
if [ "$mode" = virt ] && ! ls "$cache"/qemu-armmp/linux-image-6*-armmp_*_armhf.deb >/dev/null 2>&1; then
  mkdir -p "$cache/qemu-armmp"
  podman run --rm -v "$cache/qemu-armmp:/out:Z" -w /out docker.io/library/debian:trixie bash -c \
    'dpkg --add-architecture armhf && apt-get update -qq && apt-get download -qq linux-image-armmp:armhf &&
     apt-get download -qq "$(dpkg-deb -f linux-image-armmp_*_armhf.deb Depends | grep -o "linux-image-[0-9.+a-z-]*armmp" | head -1):armhf"'
fi
cp --sparse=always "$img" "$w/disk.img"
truncate -s 8G "$w/disk.img" # QEMU's SD card wants a power of two
dev=$(sudo losetup -Pf --show "$w/disk.img"); mnt=$w/mnt; mkdir -p "$mnt"
sudo mount "${dev}p2" "$mnt"; sudo mount "${dev}p1" "$mnt/boot/firmware"
sudo tee "$mnt/usr/local/bin/qemu-report" >/dev/null <<'EOF'
#!/bin/sh
sleep 150
# QEMU_WAIT_CODECS: up to that many seconds more for the video players (omninput-codecs.sh).
for i in $(seq 1 $((WAIT / 10))); do grep -q "^state=done" /run/omninput/codecs 2>/dev/null && break; sleep 10; done
exec >/dev/ttyAMA0 2>&1
echo ==REPORT-BEGIN==
uname -a
systemctl is-active omninput-kiosk omninput-sound seatd omninput-codecs NetworkManager
cat /run/omninput/codecs
ls -l /dev/dri 2>&1
sha256sum /var/lib/omninput/openh264/libopenh264.so.8 2>&1
dpkg-query -W -f='${Package} ${Status}
' chromium gstreamer1.0-libav uxplay libwidevinecdm0 2>&1
ps -eo pid,user,args | grep -E "omninput|gst" | grep -v grep
journalctl -b --no-pager -o short-monotonic -u omninput-kiosk | tail -n 60
journalctl -b --no-pager -o cat -u omninput-codecs | tail -n 10
echo ==REPORT-END==
sleep 5
systemctl poweroff
EOF
sudo sed -i "s/^for i in \$(seq 1 \$((WAIT/for i in \$(seq 1 \$((${QEMU_WAIT_CODECS:-0}/" "$mnt/usr/local/bin/qemu-report"
sudo chmod 755 "$mnt/usr/local/bin/qemu-report"
printf '[Unit]
After=omninput-kiosk.service
[Service]
Type=oneshot
ExecStart=/usr/local/bin/qemu-report
[Install]
WantedBy=multi-user.target
'   | sudo tee "$mnt/etc/systemd/system/qemu-report.service" >/dev/null
sudo ln -sf /etc/systemd/system/qemu-report.service "$mnt/etc/systemd/system/multi-user.target.wants/qemu-report.service"
partuuid=$(sudo blkid -s PARTUUID -o value "${dev}p2")
if [ "$mode" = raspi2b ]; then
  cp "$mnt/boot/firmware/kernel7.img" "$mnt/boot/firmware/bcm2709-rpi-2-b.dtb" "$w/"
else
  sudo cp "$(ls "$cache"/qemu-armmp/linux-image-6*-armmp_*_armhf.deb | head -1)" "$mnt/var/tmp/kernel.deb"
  # Debian's kernel, its modules indexed and the disk and display drivers in its initramfs (Pi OS builds only what
  # the running machine needs, which inside nspawn is nothing).
  sudo systemd-nspawn -q -M "qemu-check-$$" -D "$mnt" --pipe /bin/bash -c '
    dpkg -i --force-depends /var/tmp/kernel.deb >/dev/null 2>&1; rm /var/tmp/kernel.deb
    v=$(ls /usr/lib/modules | grep armmp); depmod -a "$v"
    echo MODULES=most > /etc/initramfs-tools/conf.d/qemu-check
    printf "virtio_mmio\nvirtio_pci\nvirtio_blk\next4\nvirtio_gpu\nvfat\nuinput\n" >> /etc/initramfs-tools/modules
    update-initramfs -c -k "$v" >/dev/null 2>&1'
  cp "$mnt"/boot/vmlinuz-*armmp "$w/vmlinuz"; cp "$mnt"/boot/initrd.img-*armmp "$w/initrd"
  # Under Debian's kernel Pi OS doesn't bring up the boot partition or the zram swap; neither is the kiosk's.
  sudo sed -i 's|\(/boot/firmware *vfat *\)\([^ ]*\)|\1\2,nofail,x-systemd.device-timeout=5s|' "$mnt/etc/fstab"
  sudo ln -sf /dev/null "$mnt/etc/systemd/system/systemd-zram-setup@.service"
  sudo ln -sf /dev/null "$mnt/etc/systemd/system/dev-zram0.swap"
fi
sudo umount -R "$mnt"; sudo losetup -d "$dev"
cd "$w"
if [ "$mode" = raspi2b ]; then
  timeout "$secs" qemu-system-arm -M raspi2b -m 1G -kernel kernel7.img -dtb bcm2709-rpi-2-b.dtb \
    -drive file=disk.img,if=sd,format=raw \
    -append "console=ttyAMA0,115200 root=PARTUUID=$partuuid rootfstype=ext4 rootwait dwc_otg.fiq_fsm_enable=0 initcall_blacklist=bcm2835_wdt_driver_init" \
    -netdev user,id=n0 -device usb-net,netdev=n0 \
    -display none -serial file:serial.log -monitor unix:mon.sock,server,nowait || true
else
  ( until grep -q '==REPORT-BEGIN==' serial.log 2>/dev/null; do sleep 2; done
    printf 'screendump screen.ppm\n' | socat - UNIX-CONNECT:mon.sock >/dev/null 2>&1 || true ) &
  timeout "$secs" qemu-system-arm -M virt,highmem=off -cpu cortex-a15 -smp 4 -m 2048 -kernel vmlinuz -initrd initrd \
    -append "console=ttyAMA0 root=PARTUUID=$partuuid rootfstype=ext4 rootwait" \
    -drive if=none,file=disk.img,format=raw,id=hd -device virtio-blk-device,drive=hd \
    -device virtio-gpu-pci -netdev user,id=n0 -device virtio-net-device,netdev=n0 \
    -display none -serial file:serial.log -monitor unix:mon.sock,server,nowait || true
fi
echo "== $w/serial.log"
sed -n '/==REPORT-BEGIN==/,/==REPORT-END==/p' serial.log
