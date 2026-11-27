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
  after five minutes; one computer showing at a time (a new one takes over from the one before); a computer silent for
  20 s taken off the screen; problems in plain words, as the reference receiver says them; and the DNS-SD announcement,
  answered by the app itself (`core/src/mdns.rs`). It does no I/O of its own.
- `native/screen_native.cpp` (C++, Samsung's Emscripten, `tv.js` + `tv.wasm` + `tv.worker.js`): the TV's sockets
  and its player. A network thread polls the listener, each computer's control connection and media socket, and the
  mDNS socket (224.0.0.251:5353), and hands what arrives to the page in batches; a sending thread writes; a player
  thread gives frames to the WASM Player in its lowest latency mode (ultra-low where the TV has it, else low) on
  `<video id="picture">`. Samsung's socket calls may not run on the page's main thread, hence the threads.
- `app/`: the page. `screen.js` joins the two (it knows nothing of Tizen); `native.js` binds the native module, with
  Media Source (odp's `web/page/mse.js`, copied in at build) for H.264 where a TV has no WASM Player; `ui.js` is the
  resting screen and the settings; `keys.js` the remote; `sound.js` plays the cast's sound (PCM, Web Audio) at its
  time; `main.js` starts it all.

The resting screen is the other apps' design (Android's `Resting.kt`, the Xbox app's `video.rs`): the Omninput tile
and name, the clock, this screen's name, the two steps with the PIN in the second, `omninput.app/get`, the address to
type, and against burn-in a drift a place a minute and a dim after ten quiet minutes. OK shows a PIN; Down opens the
settings (rename, forget the computers paired here); Back leaves the app. While a computer shows, every key goes to
it (Back as Escape, play/pause as Space, channel up/down as Page Up/Down, numbers as digits).

The pictures (`app/icon.png`, 512 x 423 for Smart Hub, and `app/omninput-tile.png`) come from
`tools/make-tizen-assets.py`, from the same artwork as the other apps.

## Building

Needs Rust with `wasm32-unknown-unknown`, Python, Node (tests), the odp repository beside this one (`ODP_DIR` to say
elsewhere), Samsung's Emscripten for the native module and Tizen Studio's CLI for the package.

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
| The native module built with Samsung's Emscripten; the app in the TV emulator; the WASM Player; the remote's keys on Tizen; Sockets Extension behaviour | Tizen Studio, the emulator | not yet (below) |
| Pictures and sound on a TV, latency, HEVC, 4K, the mDNS socket on a TV | Ben's Samsung TV | not yet |

The C++ module has been checked by a compiler only against stand-ins for Samsung's headers (`test/native/samsung/`),
written from Samsung's documentation and its Moonlight port (SamsungDForum/moonlight-chrome, `wasm/wasmplayer.cpp`);
the first build with Samsung's Emscripten may need small changes.

## What the emulator can and can't check

The TV emulator runs the page, the remote and (probably) the sockets: the resting screen, OK and the PIN, the
settings and rename, pairing and the control channel with `odp-check` run against the emulator through `sdb forward`
on 127.0.0.1. It has no TV video decoding, so no picture; and since TV Extension 7.0.1 it installs only apps signed
with a Samsung certificate, so even the emulator needs Ben's Samsung certificate profile.

## What needs Ben

1. **Tizen Studio's licence.** Installing Tizen Studio (and its TV Extension) accepts Samsung's Tizen Studio licence
   agreement; Ben accepts it himself (or says so).
2. **Certificates** (Tizen Studio, Tools, Certificate Manager, `+`, Samsung, TV): sign in with his Samsung account,
   create the author certificate (keep it and its password: every update must be signed with it) and the
   distributor certificate, adding his TV's DUID (from the TV in Developer Mode, or Device Manager once connected).
   The profile's name is then `TIZEN_PROFILE` for `./build.sh package`.
3. **Developer Mode on his TV:** Apps, then 1 2 3 4 5 on the remote, Developer mode On, this PC's address as the
   Host PC IP, restart the TV. Then from Tizen Studio's Device Manager (or `sdb connect <TV address>`), install with
   `tizen install -n build/OmninputScreen.wgt -t <TV>`.
4. **Seller Office** (seller.samsungapps.com): as a Public Seller the app can be published only in the United States;
   other countries need a Partner Seller contract with Samsung.

## Not in this version

One computer shows at a time (the Android and Apple TV apps split the screen between several); no meeting room yet;
no game controllers (the remote only); the delay it reports runs from capture to the player, not to the panel;
Cinema is answered as not playable here (a web app can't play another service's protected title).

Licence: Mozilla Public License 2.0 (../LICENSE); the Omninput name and logo: ../TRADEMARKS.md.
