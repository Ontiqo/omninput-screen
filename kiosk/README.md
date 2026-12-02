# Kiosks: a screen of its own

A Raspberry Pi or a spare PC behind a TV or projector that shows other computers' screens, built from the files in
this folder. Anyone may adapt it to other machines and systems (MPL 2.0, as the rest of this repository).

**The parts.** The image is an ordinary distribution (Raspberry Pi OS or Debian) with the Omninput package installed
as a component: its engine runs in kiosk mode (`OMNINPUT_KIOSK=1`). The engine is Omninput's, not open source; it is
supplied as the package from packages.ontiqo.com (`omninput_<version>_<arch>.deb`), which a kiosk built for another
machine adds in the same way. Everything else here (the build, the services, the settings file) is open, and how the
screen talks to computers is the Open Display Protocol ([odp](https://github.com/Ontiqo/odp)).

**The name.** A kiosk built from this folder works with Omninput and may say so; TRADEMARKS.md says how to name your own.

## What it does

- Started by `omninput-kiosk.service` (kiosk/) as the `omninput` user with `OMNINPUT_KIOSK=1`.
- While nothing is shown, the screen shows its name, a pairing PIN and how to add it (`omninput-cast idle`: GStreamer
  draws it straight to the display with `kmssink`). The PIN is renewed before it runs out.
- A computer adds it in Omninput › Screens › Add a screen with that PIN. Pairing is the consent: there is nobody to
  answer Ask, so a paired computer shows its screen without a question (state `display.kiosk`, `receive` always).
- A cast is shown full screen through GStreamer (`decodebin`: V4L2 on a Pi 4, VA-API or libav on a PC), scaled with
  borders to the display's own mode; the standby comes back when it ends.
- kmssink is given the DRM driver of the card with a connected display (read with DRM_IOCTL_VERSION; sysfs names the
  bus driver) and `skip-vsync` on virtual GPUs, which have no vertical blank.

## Building an image

    kiosk/build-kiosk.sh pi|pi64|pc omninput_<version>_<arch>.deb out.img [--xz]

- `pi`: one card for every Raspberry Pi: Pi 1, Zero, Zero 2 W, Pi 2 (v1.1 too), 3, 4, 5. Raspberry Pi OS Lite
  32-bit (armhf; trixie as of 2026-12) with `omninput_<version>_armhf.deb`. Its userland is ARMv6 with hard float,
  which every Pi runs; the boot partition carries a kernel for each (kernel.img for ARMv6, kernel7.img for Pi 2/3/Zero
  2 W, kernel8.img for Pi 3/4/5) and the firmware picks one. The Omninput package is built for the same ARMv6 (Rust's
  `arm-unknown-linux-gnueabihf`, linked against Raspbian). Write it with Raspberry Pi Imager and fill in its OS
  customisation (name, Wi-Fi, a user): without it Pi OS asks for a user on the console at first boot (the kiosk starts
  regardless).
- `pi64`: Raspberry Pi OS Lite 64-bit (arm64) with the arm64 package, for Pi 3, Zero 2 W, 4 and 5 only. Kept for the
  Pi 5, which has no H.264 decoder in hardware: a cast is decoded by the CPU there, and 64-bit code does that faster.
- `pc`: Debian 13 (amd64, BIOS and UEFI) from Debian's nocloud image; named `omninput-screen`.
- The package must match the image (armhf for `pi`, arm64 for `pi64`, amd64 for `pc`); the build stops otherwise.
- Runs on a Linux host with sudo, curl, sfdisk, e2fsprogs, binutils, qemu-img, systemd-nspawn, and qemu-user-static's
  binfmt for the Pi images (arm for `pi`, aarch64 for `pi64`). It installs the .deb and GStreamer (tools, base, good,
  bad, libav, `-x` for the standby's text) and enables the service. A Pi image is not made without Raspberry Pi's
  Widevine (`libwidevinecdm0`, for Cinema's protected titles), GStreamer's V4L2 plugins (`video4linux2`: the
  `v4l2h264dec` firmware decoder on Pi 1 to 4; `v4l2codecs`: the stateless `v4l2slh265dec`, HEVC on Pi 4 and 5),
  libav (H.264 on a Pi 5, which has no hardware for it), kmssink, cage and Chromium. The V4L2 decoders' elements
  only appear on a board, where the device is. Updates come through the Ontiqo apt repository the .deb adds,
  installed by themselves (unattended-upgrades: Omninput and the system's security fixes, at night; a restart at
  03:30 when one needs it).

## Checking a Pi image without a board

    kiosk/qemu-check.sh virt|raspi2b out.img

boots a test copy in QEMU and prints the engine's journal from the serial console. `virt` (Debian's armmp kernel in
the copy, virtio-gpu as the display) shows the engine and the resting screen's pipeline running and takes a screendump.
`raspi2b` boots the image's own Pi 2 kernel, but QEMU's Pi 2 resets on Pi OS's watchdog and its emulated SD card
returns bad blocks, so the userland doesn't come up there. Checked 2026-12-02 on Raspberry Pi OS armhf 2026-12-01:
the ARMv6 engine started and the resting screen was drawn on `virt`. Boards still have to show their own kernels and
KMS, hardware decoding, Widevine, HDMI-CEC and sound.

## Sound

The casting computer's sound plays on the kiosk through one PulseAudio for the whole box (`omninput-sound.service`,
system mode: nobody is signed in to run their own); the engine reaches it through `PULSE_SERVER` as a member of
`pulse-access`.

## Keyboard and mouse

A keyboard and mouse plugged into the kiosk control the computer shown on it: `omninput-cast show` reads the input
devices directly (evdev; the omninput user is in `input`), grabs them while it shows (the console behind the picture
gets nothing), and sends the pointer back as sealed odp input datagrams and keys as `input.key` through the engines.


## Its name

A paired computer names a kiosk (`display_rename` {id, value}; odp `device.rename`): the kiosk takes the name (its
standby screen and the computers' lists follow); a computer with someone at it refuses and keeps its own name.

## Settings in omninput.txt

`omninput.txt` on the boot partition (a Pi's, or a PC image's EFI partition) is read by the engine at start:

- `meeting_room=yes`: a meeting room's screen (also switched at the screen itself: the Menu key on a keyboard or the TV's remote opens Settings at rest; switched there, it wins over this line). Its code always shows (in a corner while someone presents); guests
  are forgotten when they stop.
- `tv_on_when_shown=yes` (default): when a computer starts showing, the TV is turned on and switched to this input
  over HDMI-CEC ("Image View On", "Active Source"), through the kernel's `/dev/cec*` (nothing to
  install). `no` leaves the TV alone.
- `tv_off_after_minutes=N`: the TV goes to standby after N minutes with nothing shown (0, the default: never).
- `airplay=yes` (off by default): iPhones, iPads and Macs show here through AirPlay under the screen's name, with
  their sound. The engine runs UxPlay (Debian's package, announced by avahi-daemon; both in the images) and restarts
  it when it ends or the screen is renamed. UxPlay doesn't draw on the display itself (the resting screen holds it):
  its `-vs` sink scales each frame to 1920x1080 I420 into shared memory, and while a device shows,
  the resting screen stops and `omninput-cast airplay` draws those frames (TV woken over CEC as for a cast). A
  computer casting through Omninput takes over.

## Protected films (PC images)

Cinema plays protected titles (Netflix and similar) in a browser that carries a licensed DRM module. Only Google
(Widevine) and Microsoft (PlayReady) license those, to browser and device makers, so Omninput can't carry one. The
Pi image's Chromium has Raspberry Pi's licensed Widevine. On a PC image the owner can ask for Google Chrome: set
`protected_films=yes` in `omninput.txt` on the image's boot partition (the EFI partition, editable from any
computer), and at the next start with a network `omninput-protected-films.service` installs Chrome from Google's own
repository (`dl.google.com`); Cinema then uses it. Off by default; nothing
of Google's is in the image.
