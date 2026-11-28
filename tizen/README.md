# Omninput Screen for Samsung TVs (Tizen)

A Tizen TV web app: the TV shows a computer's screen when Omninput (or any ODP host) casts to it, and the remote's
keys go back. It is an ordinary ODP screen on the network: it announces itself as `_odp-receiver._tcp`, listens on
54330 (or 54331, 54332, any free port), pairs with the PIN it shows and takes media on UDP, so computers treat it as
they treat the Android TV and Apple TV apps.

For Samsung TVs from 2021 on (Tizen 6.0 and later): the TV's sockets for web apps (Samsung's Tizen Sockets Extension)
and its WASM Player came with the 2021 models.

## How it is made

- `core/` (Rust, WebAssembly `core.wasm`): odp's web receiver (`odp-web`: pairing, encryption, the shared clock,
  frames, NACKs) once for each computer connected, plus the screen's part: one PIN for every connection, which runs out
  after five minutes; up to four computers side by side (the newest focused: the remote's keys, the sound and the game
  controllers go to it), as many as the TV plays at once (when it refuses another picture, the one showing longest
  makes way, and the screen says so); a meeting room (a PIN always showing, each guest forgotten once it has shown and
  left); owners watching and ending who shows (ODP 1.1 `room.*`); game controllers as controllers (input kind 4, to a
  computer that takes them); a computer silent for 20 s taken off the screen; problems in plain words, as the reference receiver says them; and the DNS-SD announcement,
  answered by the app itself (`core/src/mdns.rs`). It does no I/O of its own.
- `native/screen_native.cpp` (C++, Samsung's Emscripten, `tv.js` + `tv.wasm` + `tv.worker.js`): the TV's sockets
  and its player. A network thread polls the listener, each computer's control connection and media socket, and the
  mDNS socket (224.0.0.251:5353), and hands what arrives to the page in batches; a sending thread writes; a player
  thread gives frames to the WASM Player in its lowest latency mode (ultra-low where the TV has it, else low), one
  player per tile on `<video id="picture">` … `"picture3"`. Samsung doesn't say how many pictures a TV plays at once,
  so the app asks for each and takes the TV's no as its limit. Samsung's socket calls may not run on the page's main thread, hence the threads.
- `app/`: the page. `screen.js` joins the two (it knows nothing of Tizen); `native.js` binds the native module, with
  Media Source (odp's `web/page/mse.js`, copied in at build) for H.264 where a TV has no WASM Player; `ui.js` is the
  resting screen and the settings; `keys.js` the remote; `sound.js` plays the cast's sound (PCM, Web Audio) at its
  time; `main.js` starts it all.

The resting screen is the other apps' design (Android's `Resting.kt`, the Xbox app's `video.rs`): the Omninput tile
and name, the clock, this screen's name, the two steps with the PIN in the second, `omninput.app/get`, the address to
type, and against burn-in a drift a place a minute and a dim after ten quiet minutes. OK shows a PIN; OK held makes
this a meeting room's screen (or not); Down opens the settings (rename, meeting room, forget the computers paired
here); Back leaves the app. While a computer shows, every key goes to it (Back as Escape, play/pause as Space, channel
up/down as Page Up/Down, numbers as digits); with several side by side, OK held moves the keys to the next; in a
meeting room, Back held sends the focused presenter away. Game controllers (Bluetooth or USB) go as controllers to a
computer that takes them (the W3C Gamepad API, polled each frame).

The pictures (`app/icon.png`, 512 x 423 for Smart Hub, and `app/omninput-tile.png`) come from
`tools/make-tizen-assets.py`, from the same artwork as the other apps.

## Building

Needs Rust with `wasm32-unknown-unknown`, Python, Node (tests), the odp repository beside this one (`ODP_DIR` to say
elsewhere), Samsung's Emscripten for the native module and Tizen Studio's CLI for the package.

- **Samsung's Emscripten** (1.39.4.7, fastcomp; developer.samsung.com, WebAssembly, Download): unzip, then once
  `emsdk activate latest-fastcomp` in `emscripten-release-bundle/emsdk` (it writes `~/.emscripten`); then
  `EMSDK=<that emsdk folder> ./build.sh native`. It brings its own Python 2 and Node; the build script uses them.
  The WASM Player and Sockets Extension headers are in its `system/include/samsung`.
- **Tizen Studio's CLI** (6.1, per user, e.g. `~/tizen-studio`): `TIZEN_STUDIO=~/tizen-studio`. Its installer and
  `package-manager-cli.exe` ask Windows for admin rights they don't need: run them with
  `__COMPAT_LAYER=RunAsInvoker`. The web CLI alone packs and signs; the TV Extension (emulator, Samsung
  certificates) is a Package Manager install of its own. Run the Package Manager where `cmd` runs scripts from the
  current folder: with `NoDefaultCurrentDirectoryInExePath` set, every package's `install.bat` fails and an update
  can leave Tizen Studio half removed.
- **A certificate profile**: `tizen certificate` and `tizen security-profiles add` make a plain Tizen one on the
  computer (enough to pack and check the package); TVs and the TV emulator take only a Samsung one (below).

```
./build.sh core       # core.wasm and the page into build/widget
./build.sh test       # core, then the app's logic against odp-check on 127.0.0.1
./build.sh native     # tv.js, tv.wasm, tv.worker.js (emcc on PATH, or EMSDK set)
TIZEN_PROFILE=<profile> ./build.sh package   # build/OmninputScreen.wgt, signed with that certificate profile
./build.sh            # core, native and package
cd core && cargo test # the receiver and the announcement
test/native/run.sh    # on Linux: the native module's network thread with POSIX sockets
```

`wasm-for-older-tvs.py` rewrites one encoding in `core.wasm` (Rust writes `call_indirect`'s table number in the form
Chromium 96 reads; 2021 and 2022 TVs read only the older one) and fails if the module needs anything a 2021 TV's
engine lacks.

To look at the resting screen on a computer: `test/preview.html` (`?pin=123456`, `?problem=...`, `?settings`, `?dim`).

## What is checked where

| What | Where | Result |
|---|---|---|
| Pairing with the PIN, a wrong PIN said and the PIN kept, the PIN leaving once used and after five minutes, a paired computer coming back, showing, a second computer taking over, a silent computer taken off, a rename announced | `cargo test` in `core/` | passes |
| DNS-SD answers (browse, instance, host, one-shot queries, compressed names, goodbye) | `cargo test` in `core/` | passes |
| The app's logic (`screen.js` with `core.wasm`) against `odp-check`, Node's sockets on 127.0.0.1 in place of the TV's: Basic (wrong PIN refused, pairs, H.264, paired host back, session.start, clock pings, key frame after a loss, NACK, replay ignored), Synced (sync.latency), Interactive (a key from the screen), Cinema (answered) | `./build.sh test` on Windows | all pass: ODP Basic, Synced, Interactive, Cinema |
| The native module's network thread: listening, connecting, control bytes both ways (200 kB back whole), media both ways, the computer closing, the screen closing; the mDNS socket joining 224.0.0.251:5353 | `test/native/run.sh` on Linux (Fedora) | passes |
| The announcement on a real network | `core/examples/announce.rs` on Linux, `avahi-browse -rt _odp-receiver._tcp` | resolved: name, address, port 54330, TXT `v id fp name paired role` |
| `core.wasm` loads in an engine without reference types | `wasm-for-older-tvs.py` | features used: bulk memory, sign extension, non-trapping float-to-int (all in Chromium 76) |
| The resting screen and the settings at 1920 x 1080 | `test/preview.html` in Chrome | as the other apps |
| The native module built with Samsung's Emscripten 1.39.4.7 against Samsung's own WASM Player and socket headers | `./build.sh native` on Windows | builds without errors or warnings: `tv.js`, `tv.wasm` (104 kB), `tv.worker.js`, `tv.js.mem` |
| The package | `./build.sh package` with a plain Tizen certificate | `OmninputScreen.wgt`, 415 kB, signed (author and distributor signatures) |
| The app in the TV emulator; the WASM Player; the remote's keys on Tizen; Sockets Extension behaviour (`tizentvwasm` in the TV's engine; nothing else provides it) | the TV emulator | not yet: installed, but it listens on all interfaces (a firewall dialog here) and installs only Samsung-signed apps (below) |
| Pictures and sound on a TV, latency, HEVC, 4K, the mDNS socket on a TV | Ben's Samsung TV | not yet |

The C++ module follows Samsung's own Moonlight port (SamsungDForum/moonlight-chrome, `wasm/wasmplayer.cpp`) for the
WASM Player. On Linux it is built against stand-ins for Samsung's headers (`test/native/samsung/`) to check the
network thread with ordinary sockets; the TV build uses Samsung's real headers.

## What the emulator can and can't check

The TV emulator (TV Extension 10.0, `tv-samsung-10.0-x86_64`) would run the page, the remote and probably the
sockets: the resting screen, OK and the PIN, the settings and rename, pairing and the control channel with
`odp-check` through `sdb forward`. It has no TV video decoding, so no picture; and it installs only apps signed with a
Samsung certificate.

**It listens on every network interface,** so it raises a Windows Firewall dialog: its QEMU forwards the TV's sdb
ports (26101, 26102) from host ports base+1 and base+2 with no host address (0.0.0.0), and checks base+3 by binding
0.0.0.0 (`init_sdb_and_vm_base_port`, `hostfwd_try_add`, `check_port_bind_listen` in `emulator-x86_64.exe`). It is
therefore not run on Ben's PC.

**It runs on the Lenovo laptop (checked 2026-11-28).** Windows Hypervisor Platform is on there; the SDK's `jdk`,
`tools` and `platforms/tizen-10.0/tv-samsung` are copied to `C:\work\tizen-studio` (with `sdk.info` pointing there and
the data in `C:\work\tizen-studio-data`). `em-cli create -n tv10 -p tv-samsung-10.0-x86_64` made the emulator. It must
be started from a scheduled task (S4U logon, `cmd /c em-cli.bat launch -n tv10`): started from an SSH session it is
killed when the session ends. A task's session shows no firewall dialog. `sdb devices` then lists `emulator-26101`
within about a minute. The emulator has no root (`sdbd_rootperm:disabled`). Installing works as the Tizen CLI does it:
`sdb push` to `/home/owner/share/tmp/sdk_tools/tmp/`, then `sdb shell 0 vd_appinstall OntiqoScrn <path>`. With the
plain Tizen certificate the install is refused: `install failed[118, -12] ... Invalid certificate chain`. 

**With the Samsung certificate (profile `omninput`, 2026-11-28) it installs and runs:** `install completed`; the app
starts (Tizen 10.0, Chromium 130, `tizentvwasm` with `SocketsHostBindings`), shows the resting screen, and OK gives a
PIN. Run it with `sdb shell 0 debug OntiqoScrn.OmninputScreen` (prints the inspector's port), `sdb forward` that port
and TCP 54330, then the DevTools protocol for keys and the PIN, as `test/chromium.js` does. **But the emulator's sockets
refuse it:** `socket(AF_INET, SOCK_STREAM)` in the networking thread fails with EAFNOSUPPORT, so the screen says
"Couldn't start listening for computers: … (Address family not supported by protocol)" and pairing can't start.
Samsung's documents don't say whether the emulator supports the Sockets Extension; the same build hasn't been tried on
a real TV yet. Next: a real Samsung TV (Samsung's Remote Test Lab has them), which says whether this is the emulator or
the app.

**Samsung's Remote Test Lab (tried 2026-11-28, account signed in on this PC's Chrome):** real TVs from 2019 to 2026
(Tizen 9.0 on the 2025 QN55QN80F), 20 free credits, 2 per 30 minutes; a booking opens a web client (screen, remote,
Video, Audio Out, SDB, Reboot) in a pop-up, framed from s-tomato.co.kr. Installing our app needs SDB, which goes through
Samsung's `sdbproxy` (the "RTL TV Tools" extension: `sdbproxy.exe create_sdb_proxy "<sdbproxy:… link>"`, registered as
the `sdbproxy:` URL handler; on the laptop at `C:/work/tizen-studio/tools/sdbproxy`). Pressing SDB → Confirm in the
client gave no `sdbproxy:` link at all (a capture-only handler on this PC received nothing, and Chrome showed no
prompt), so the session ended without SDB. Then installed as Samsung's `install.BAT` does (Package Manager refuses a local repository file: it wants a URL):
`sdbproxy.exe` and `sdb.exe` in `%LOCALAPPDATA%\sdbproxy`, the `sdbproxy:` handler under `HKCU\Software\Classes\sdbproxy`
(left in place on this PC for the next try). Ben pressed SDB → Confirm himself in a fresh session: still nothing, no
prompt from Chrome. Still to try: the full RTL TV Tools install through Tizen Studio's Package
Manager on the machine running the browser, then SDB from a session opened by hand (the client refuses a second copy
of its frame: `duplicated_access_fail`). The distributor certificate will also need that TV's DUID (`sdb shell 0
getduid` once connected), which means a new distributor certificate in Certificate Manager (Ben's Samsung sign-in).

## What needs Ben

Installed on his PC (per user, no admin), under `C:\Users\ben\tizen-studio`: Tizen Studio 6.1 with its IDE, the TV
Extension 10.0 with its emulator, the Samsung Certificate Extension and Certificate Manager. Ben accepted Tizen
Studio's licence, the TV App SDK licence and the Certificate Extension's on 2026-11-27.

1. **Developer Mode on the TV** (for its DUID and to install the app): on the TV open **Apps**, press **1 2 3 4 5** on
   the remote, turn **Developer mode** On, type this PC's address as **Host PC IP**, then restart the TV (hold the
   power button until it restarts). The TV and the PC must be on the same network.
2. **Connect the PC to the TV:** `C:\Users\ben\tizen-studio\tools\sdb.exe connect <TV's address>` (the TV's address:
   Settings, General, Network, Network Status, IP Settings). `sdb devices` then lists it. Its DUID:
   `sdb shell 0 getduid` (Certificate Manager also reads it from a connected TV).
3. **Certificates** (the sign-in is Ben's): run `C:\Users\ben\tizen-studio\tools\certificate-manager\certificate-manager.exe`;
   **+** (a new profile), **Samsung**, device type **TV**, a profile name (say `omninput`), **Create a new author
   certificate**: an author name and a password (keep both: every update of the app is signed with this
   certificate), then **Sign in with Samsung account**. Next **Create a new distributor certificate**, privilege
   **Public**, and the DUIDs: **Read from connected device(s)** with the TV connected, or paste the DUID from step 2
   (more TVs later means a new distributor certificate). Finish, and tell the session where the certificate files
   (under `C:\Users\ben\SamsungCertificate\<profile>`) and the password are kept.
4. Then `TIZEN_PROFILE=omninput ./build.sh package` and, on the TV, `tizen install -n build/OmninputScreen.wgt -t
   <TV's sdb name>`; the session can do this part.
5. **Seller Office** (seller.samsungapps.com): as a Public Seller the app can be published only in the United States;
   other countries need a Partner Seller contract with Samsung.

## Not in this version

One computer shows at a time (the Android and Apple TV apps split the screen between several); no meeting room yet;
no game controllers (the remote only); the delay it reports runs from capture to the player, not to the panel;
Cinema is answered as not playable here (a web app can't play another service's protected title).

Licence: Mozilla Public License 2.0 (../LICENSE); the Omninput name and logo: ../TRADEMARKS.md.

### Research on both Samsung blockers (2026-11-28)

- **Remote Test Lab, SDB does nothing:** Samsung's SDB guide has this exact case ("Terminals are not showing up when
  the SDB button is clicked"): in `%LOCALAPPDATA%\sdbproxy\proxy.json` set `"proxy_server": ""` and
  `"manual_setting": true`. Its supported list names Windows 10 64-bit, not 11. Once SDB connects, the TV shows in
  Device Manager and a .wgt installs from there (one forum user's install on a 2024 TV never appeared on screen;
  unsolved). The distributor certificate needs that TV's DUID. Support: rtl.support@samsung.com.
- **EAFNOSUPPORT from socket():** nothing official explains it or says whether the emulator supports the Sockets
  Extension. Leads from other projects' notes (xbmc `docs/wasm/SOCKETS.md`, OpenIPTV `docs/testing.md`,
  kick-tv-tizen `experiments/tv-lan`): `SocketsManager` exists only in workers; Emscripten proxies socket syscalls to
  the main thread by default, where only `SocketsHostBindings` exists; the Tizen socket library is linked only with
  the filesystem on; the runtime returns Linux errno values. kick-tv-tizen ran a TCP listener on a 2021 TV built with
  `-s ENVIRONMENT_MAY_BE_TIZEN -s SOCKET_HOST_BINDINGS=0 -s ENVIRONMENT=worker`. Next checks: whether our
  `socket()` runs in the networking thread or is proxied to the main thread, and a build with those flags.
