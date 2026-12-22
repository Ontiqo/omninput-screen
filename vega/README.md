# Omninput Screen for Vega OS (Fire TV)

Amazon's newer Fire TV sticks run Vega OS, a Linux with React Native apps (no Android apps); older Fire OS sticks run
the Android app (`android/`). This is the same screen as on Android TV, Apple TV and Xbox: odp's reference receiver
(Rust) listens on 54330, announces `_odp-receiver._tcp`, pairs, keeps the shared clock, decodes Opus and sends the
remote and game controllers back. Nothing on the computer changes for a Vega TV.

- `native/`: the receiver as a static library: `odp-receiver`, the DNS-SD announcement (Samsung's `tizen/core/src/
  mdns.rs`, the same file), and each access unit as fragmented MP4 for Media Source (H.264 and HEVC).
- `receiver/`: a Vega Turbo Module (C++) over that library: the receiver's events to JavaScript, the pictures as MP4
  segments (`take()`), and the sound played natively through Vega's AudioStream at each frame's time.
- `app/`: the React Native app: the resting screen (name, PIN, address), the pictures through W3C Media (a
  `VideoPlayer` on a `MediaSource` per computer, held to the shared clock as odp's web page holds its `<video>`), the
  settings (rename, meeting room, forget), the remote (`useTVEventHandler`, `useKeplerBackHandler`) and game
  controllers (`useGamepadEventHandler`).
- `test/vvd-check.sh`: the app in the Vega Virtual Device against odp-check.

```
source ~/vega/env
./build.sh test          # the native tests
./build.sh debug         # app/build/<arch>-debug/omninput-screen_<arch>.vpkg (armv7: Fire TV; x86_64/aarch64: VVD)
BUILD_NUMBER=2 ./build.sh release   # app/build/<arch>-release/…; raise BUILD_NUMBER for every Appstore upload
vega virtual-device start && ./build.sh check    # the app in the Vega Virtual Device against odp-check
```

Needs Ubuntu (20.04 or later) or macOS with the Vega SDK (Amazon has no Windows SDK), KVM for the virtual device,
Rust (rustup; the script adds the targets and links with the SDK's own clang and sysroots), Node 20+, and odp beside
this repository (or `ODP_DIR`).

## Why this design (Amazon's documentation and the SDK, December 2026)

- **SDK and tools**: macOS or Ubuntu only; Windows and WSL aren't supported. One installer
  (`curl -fsSL https://sdk-installer.vega.labcollab.net/get_vvm.sh | bash`, `NONINTERACTIVE=true` for no questions)
  puts the `vega` CLI, the SDK (2.0.15159, about 5 GB) and the Vega Virtual Device in `~/vega`; no Amazon sign-in and
  no licence to click through, but the SDK's files say they are licensed under Amazon's Program Materials License
  Agreement ([PML](https://developer.amazon.com/support/legal/pml)). Telemetry is on by default; off with
  `~/vega/telemetry/config.json` `{"optIn": false}`.
  [install](https://developer.amazon.com/docs/vega/2.0/install-vega-sdk.html),
  [telemetry](https://developer.amazon.com/docs/vega/2.0/telemetry.html)
- **Virtual device**: Vega OS 2.0 (Linux 6.1, Yocto) in Android's emulator, x86_64 on Intel and aarch64 on Apple
  silicon, needing KVM on Linux. Apps run sandboxed as `app_user`. The package must match the host (x86_64 there);
  Fire TV sticks take armv7. [run apps](https://developer.amazon.com/docs/vega/2.0/run-apps.html),
  [VVD issues](https://developer.amazon.com/docs/vega/0.23/kvd-issues.html)
- **Native code**: Turbo Modules in C++ are the documented way to native code; standard C/C++ libraries and code
  that needs only them are supported, and libraries not in the OS go in the app's package.
  [Turbo Modules](https://developer.amazon.com/docs/vega/2.0/create-turbo-module.html),
  [porting libraries](https://developer.amazon.com/docs/vega-api/0.24/porting-libraries.html),
  [linker namespacing](https://developer.amazon.com/docs/vega/2.0/linker-namespacing.html).
  The SDK's sysroots are glibc 2.35 for armv7 (hard float), aarch64 and x86_64, so Rust's `*-linux-gnu` targets fit
  and the whole receiver comes along. That is why this isn't the webtv dial-out core: Hermes has no WebAssembly, and
  dialling out isn't needed where the app can listen.
- **Networking**: nothing is documented beyond NetInfo and fetch/WebSocket in JavaScript, but native code has Linux's
  sockets, and an app may listen on TCP and UDP and join multicast groups (checked below). Vega OS runs avahi-daemon
  on 5353; the app's own responder shares the port (SO_REUSEADDR/SO_REUSEPORT), as on Samsung. Vega refuses
  connections to an app's port over 127.0.0.1 (EHOSTUNREACH); the device's own address works.
- **Video**: W3C Media (HTMLMediaElement, MSE, EME) over GStreamer; H.264 to 4K60 High 5.2, HEVC to 4K60 Main 10,
  AV1. No low-latency mode is documented. The native W3C Media interface (`w3cmedia.idl` in the SDK) also has "Media
  Sample Source Extension", demuxed samples injected from C++: the route to try if MSE holds too much on a stick.
  [media player](https://developer.amazon.com/docs/vega/2.0/media-player.html),
  [setup](https://developer.amazon.com/docs/vega/2.0/media-player-setup.html),
  [MSE players](https://developer.amazon.com/docs/vega/2.0/mse-players.html)
- **Sound**: the receiver decodes Opus to PCM; `KeplerAudioInterface`'s AudioStream plays 48 kHz 16-bit stereo,
  with audio focus as media, and states its latency (sent to the computer as `sync.output`).
- **This screen's panel over a picture** (../SCREENS.md): **Menu** opens it. In the virtual device Back reaches the app
  only once it is let go (press and release together, however long it was held), and Menu only as a release; a held
  button's press comes again every 200 ms. `test/panel-check.sh` drives it with a Release vpkg: in a Debug one, Menu also
  opens React Native's own menu. Build with the virtual device stopped if the machine has under 8 GB.
- **Input**: `useTVEventHandler` (D-pad, select, back, play/pause, numbers), `useKeplerBackHandler`,
  `useGamepadEventHandler` (buttons, sticks, triggers).
  [gamepad](https://developer.amazon.com/docs/react-native-vega/0.83/useGamepadEventHandler)
- **Store**: a `.vpkg` through the Developer Console, as for Fire OS apps. With the same package id
  (`app.omninput.screen`) it goes under the Fire OS app's listing, on its own Vega release track, its build number
  raised for each upload; the manifest's main category is required; Amazon expects a test on a real device first.
  [submission](https://developer.amazon.com/docs/vega/2.0/app-submission.html)

## Checked (2026-12-02, SDK 2.0.15159, Vega Virtual Device x86_64)

The virtual device ran in an Ubuntu 24.04 VM on the Fedora test desktop (nested KVM, 6 GB, GL through Mesa's
software renderer); `vega virtual-device start` needs a desktop session for its window, and the virtual device asks
for 4 GB and 4 cores, so the image's `config.ini` was set to 2 GB and 2 cores for that VM.

- `cargo test` in `native/`: the MP4 muxer (H.264, HEVC codec strings and hvcC, media time) and the DNS-SD answers.
- The receiver builds for armv7, aarch64 and x86_64 against the SDK's sysroots; the Turbo Module links all three with
  `-z defs`; the app builds Debug and Release `.vpkg`s for all three.
- `./build.sh check` in the virtual device: **odp/1.5: Basic, Synced, Interactive, Rooms**. The PIN comes up with OK
  on the remote (injected with `inputd-cli`); a wrong PIN is refused, the right one pairs, the computer comes back
  without a PIN, clock pings, key frame requests, NACKs and replay protection pass, the delay is reported, OK on the
  remote reaches the computer as a key, and the room's presenter list answers. Cinema and monitor inputs are
  skipped, as on the other TVs.
- On screen (the emulator's screenshots): the resting screen with name, PIN and address; the settings (▼, then the
  remote moves through them); odp-check's H.264 colour bars at 1280x720 filling the screen. The delay from capture to
  the picture settled near 250 ms there.
- An Opus cast (`odp-check --show`): the app opened its AudioStream (`com.amazon.audio.stream` connected, an
  "audio-playback" session in the resource manager). Not heard: the virtual device's sound wasn't listened to.
- DNS-SD from inside the virtual device: a one-shot `_odp-receiver._tcp.local` query got the app's PTR, SRV, TXT
  (`id`, `fp`, `name`, `paired`, `role=receiver`, `pin=remote`) and A records, with avahi on the same port.

## Not checked yet, or not working

- **A Fire TV stick** (the Fire TV Stick 4K Select is the Vega one): picture latency on the real decoder, the sound,
  computers on the network finding it (the virtual device sits behind QEMU's NAT, so odp-check ran inside it), several
  pictures at once (`caps.streams` says 1 until measured), game controllers.
- **HEVC**: the muxer makes it and Vega's player takes it (`hvc1.1.6.L93.90 is supported`, segments appended and
  played), but in the virtual device its frames show black while H.264 shows. The app lists only H.264 until a stick
  shows HEVC: add the `hevc` line back in `caps()` in `app/src/App.tsx`.
- **A keyboard on the TV**: Vega's key listener (`useAddKeyEventListenerCallback`, SDK 2.0.15159) stops the app's
  JavaScript in the virtual device: used at start, the app was killed as not responding while creating its surface;
  used while a picture shows, no more pictures were taken and no keys went. So the app doesn't pass on a keyboard
  yet; the remote's keys (arrows, OK, Back, play/pause, numbers) do go. Try again on a stick and with later SDKs.
- OK held to move between computers, and rename (the TV's on-screen keyboard), weren't driven in the check.
- The app's icon: `app/assets/image/omninput_screen_icon.png` (512x512 PNG, the store icon), named in the manifest's
  `[package] icon = "@image/..."` as Amazon's manifest reference asks (2026-12-19). Vega documents no splash image.

## Ben's steps

1. **Developer Console** (the account exists): on the Omninput Screen Fire TV listing, add the Vega release track and
   upload `app/build/armv7-release/omninput-screen_armv7.vpkg`; target "Amazon Vega TV". The listing needs the icon
   and screenshots (none in the app yet). Before the first submission Amazon wants identity verification (owner,
   government ID), as for the Fire OS app.
2. **A Vega stick** for the checks Amazon expects before submission: a Fire TV Stick 4K Select. Developer mode
   ([Amazon's steps](https://developer.amazon.com/docs/vega/2.0/developer-mode)): on the stick, Settings › My Fire TV
   › About, select the device name and press OK seven times, then Developer options › Developer Mode › Continue shows
   a 6-character code. On a machine with the SDK (I can set it up on the iMac or a Linux VM), `vega devmode login`
   opens Amazon's sign-in in a browser: sign in with the developer account and choose **Allow** (yours to do). Then
   `vega devmode enable-device --code <code>`; the stick restarts and `vega device list` finds it on the network.
   Tell me when it's there and I'll run the checks above on it (picture, latency, sound, HEVC, a keyboard).
3. Optional: the SDK's licence (PML, link above) applies to building with it; nothing was accepted on your behalf, the
   installer has no prompt for it.
