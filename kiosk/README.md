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
  `-x` for the standby's text, and the codec-free parts of bad listed under "Video players") and enables the
  services. A Pi image is not made without GStreamer's V4L2 plugins (`video4linux2`: the `v4l2h264dec` firmware
  decoder on Pi 1 to 4; `v4l2codecs`: the stateless `v4l2slh265dec`, HEVC on Pi 4 and 5) and kmssink. The V4L2 decoders' elements
  only appear on a board, where the device is. Updates come through the Ontiqo apt repository the .deb adds,
  installed by themselves (unattended-upgrades: Omninput and the system's security fixes, at night; a restart at
  03:30 when one needs it).

## Video players

No video codec is in an image: the screen fetches them the first time it reaches the internet, over a cable at its
first start or over the first Wi-Fi network it joins, and keeps trying until they're all here
(`omninput-codecs.service`, `omninput-codecs.sh`; NetworkManager's dispatcher, `90-omninput-codecs`, wakes it when a
network comes up). How it is going is in `/run/omninput/codecs`, and the resting screen says it along the bottom:
not on a network (plug in a cable, or Menu, then Network), on a network without the internet (or one that wants a
sign-in page), fetching with a percentage, or why it failed and that it tries again every minute. Each also says what
can't work until then: computers' screens on a screen with no H.264 decoder yet, else films and AirPlay.

What a screen decodes with, in this order (`GST_PLUGIN_FEATURE_RANK` in `omninput-kiosk.service`):
1. The hardware's decoder, licensed with the chip: V4L2 on a Pi (`v4l2h264dec` on Pi 1 to 4, `v4l2slh265dec` HEVC on
   Pi 4 and 5), VA-API on a PC (`vah264dec`, `vah265dec`, `vaav1dec`). These GStreamer parts are in the image, copied
   from the bad plugins with no codec of their own (`/usr/lib/omninput/gstreamer-1.0`: kms, the parsers, v4l2codecs,
   va, shm, and OpenH264's plugin).
2. Cisco's OpenH264 2.6.0, downloaded from Cisco (`ciscobinary.openh264.org`) and checked against its SHA-256, into
   `/var/lib/omninput/openh264` on the service's library path: software H.264 (a Pi 5, a PC without VA-API).
   Cisco's licence for it is [OPENH264-BINARY-LICENSE.txt](OPENH264-BINARY-LICENSE.txt) (also in the image, under
   `/usr/share/doc/omninput-kiosk/`). As it asks: the binary is only ever downloaded from Cisco onto the screen,
   never carried in an image; the person at the screen switches it off and on in Settings, About (the library is set
   aside and not fetched again; `openh264=no` in omninput.txt leaves it out and removes it); and where it is switched,
   the screen says "OpenH264 Video Codec provided by Cisco Systems, Inc.". A Pi 1 or Zero doesn't get it (Cisco's
   32-bit build is ARMv7); they decode H.264 in hardware.
3. From the system's archive (Raspberry Pi OS or Debian): `gstreamer1.0-plugins-bad`, `gstreamer1.0-libav`
   (AirPlay's sound, and the last fallback), `chromium` (Cinema), `uxplay` (AirPlay) and, on a Pi,
   `libwidevinecdm0`.

The build stops if a package or library that carries a codec got into the image. PulseAudio's dependency on
`libasound2-plugins` (which brings libavcodec, for ALSA programs a kiosk doesn't run) is met by a small package of
the build's own, `omninput-kiosk-sound`.

## Network

A cable needs nothing (NetworkManager runs every network, on a PC image too). Wi-Fi is joined either at the screen
(Menu, then Network: the networks in range; a password typed on a keyboard, or with the remote: up and down pick a
character, right adds it, left removes it, OK joins) or from omninput.txt (`wifi_name`, `wifi_password`,
`wifi_country`, `wifi_hidden`), applied at every start by `omninput-network.service`; the password is taken out of
the file once saved. Raspberry Pi Imager's own Wi-Fi settings work as before. The engine's user may use
NetworkManager through a polkit rule (`50-omninput-kiosk.rules`). A PC image carries Debian's Wi-Fi firmware
(Intel, Realtek, Atheros, Broadcom, MediaTek) and NetworkManager runs its cable too (netplan renders through it).

The screen's text consoles have no login, and the kernel's messages stay off them: the console shows for a moment
whenever the resting screen redraws, and a keyboard typing a Wi-Fi password into the settings must not type into a
login prompt as well. Reach a kiosk over SSH (Raspberry Pi Imager's settings turn it on).

## Checking a PC image without a PC

    kiosk/qemu-pc-check.sh offline|nointernet|internet|wifi out.img

boots a test copy in QEMU (`q35`, virtio-gpu) and prints a report from the serial console, with screendumps: no
network, a network with no way out, the internet (waits until the video players are fetched, and checks Cisco's
OpenH264 decodes), and Wi-Fi through two simulated radios (`mac80211_hwsim`), one an access point, the screen's own
settings driven by key presses through QEMU's monitor.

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

- `meeting_room=yes`: a meeting room's screen (also switched at the screen itself: ▼ or Menu on a keyboard or the TV's remote opens the settings at rest (omninput-screen SCREENS.md); switched there, it wins over this line). Its code always shows (in a corner while someone presents); guests
  are forgotten when they stop.
- `tv_on_when_shown=yes` (default): when a computer starts showing, the TV is turned on and switched to this input
  over HDMI-CEC ("Image View On", "Active Source"), through the kernel's `/dev/cec*` (nothing to
  install). `no` leaves the TV alone.
- `tv_off_after_minutes=N`: the TV goes to standby after N minutes with nothing shown (0, the default: never).
- `airplay=yes` (off by default): iPhones, iPads and Macs show here through AirPlay under the screen's name, with
  their sound. The engine runs UxPlay (Debian's package, fetched with the video players; announced by avahi-daemon, in the images) and restarts
  it when it ends or the screen is renamed. UxPlay doesn't draw on the display itself (the resting screen holds it):
  its `-vs` sink scales each frame to 1920x1080 I420 into shared memory, and while a device shows,
  the resting screen stops and `omninput-cast airplay` draws those frames (TV woken over CEC as for a cast). A
  computer casting through Omninput takes over.

## Protected films (PC images)

Cinema plays protected titles (Netflix and similar) in a browser that carries Google's Widevine.
- A Pi image's Chromium has Raspberry Pi's licensed Widevine (`libwidevinecdm0`, fetched with the video players).
- A PC image uses castLabs Electron for Content Security (Electron with Widevine through Chromium's component
  updater; free, MIT licensed): `kiosk/cinema` is the app, `/usr/lib/omninput/omninput-cinema` starts it with the
  arguments the engine gives Chrome, and `omninput-codecs.sh` fetches castLabs' Linux x64 build from
  github.com/castlabs/electron-releases at the first internet connection, checked against castLabs' published
  SHA-256 (it carries Chromium's H.264 and AAC decoders, so it isn't in the image). It downloads Google's Widevine CDM
  itself the first time Cinema runs. Linux needs no VMP signing. `omninput-cinema --check-widevine` prints the CDM's
  status and whether a page can use it.
- As a fallback, `protected_films=yes` in `omninput.txt` makes `omninput-protected-films.service` install Google Chrome
  from Google's own repository (`dl.google.com`) at the next start with a network; Cinema then prefers it. Off by
  default. Nothing of Google's is in the image.
