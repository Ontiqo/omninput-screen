# Omninput Screen for LG (webOS) and Hisense (VIDAA) TVs

A TV web app: these TVs' apps can only make outgoing connections (no listening sockets, no UDP, no mDNS), so this
screen **dials the computers** (odp 1.4 Connect-out): it keeps a WebSocket open to each computer running Omninput
(TCP 54334), and each connection a computer wants (pairing, a cast) comes over a WebSocket of its own. To Omninput it is
an ordinary screen (odp's `odp-out` bridge in the engine).

It is the Samsung app with another network part: `tizen/core` (the receiver, as WebAssembly: several computers side
by side, meeting rooms, controllers, the PIN) and `tizen/app`'s screen logic, resting screen, settings, remote keys and
sound, plus here:

- `app/net.js`: connect-out (lobby and dials over WebSockets). Finds computers by trying the TV's own network on 54334
  (LG says the TV's address; elsewhere WebRTC may), and where the TV's address is unknown (VIDAA, Titan OS, VIZIO) by
  knocking on the router address (.1, .254) of the networks homes use most and looking through those that answer;
  and by addresses typed in the settings ("Add a computer by its address").
- `app/player.js`: Media Source pictures (H.264), one `<video>` per computer side by side.
- `app/main.js`: start-up, the remote, leaving, reading aloud where the TV does it, game controllers; the same on
  every connect-out TV.
- `app/platform.js`: what differs per TV (`TvPlatform`): here LG and VIDAA (the TV's address from LG's connection
  manager, Back 461, `webOS.platformBack()`). `../titan` and `../vizio` are this page with their own `platform.js`,
  served from a web address (`./build.sh titan`, `./build.sh vizio`).

```
./build.sh          # build/app (and build/*.ipk with LG's CLI: npm install -g @webos-tools/cli)
./build.sh test     # the logic in Node against odp-check --out
./build.sh titan    # ../titan/build/site (and vizio: ../vizio/build/site)
node test/net.js    # finding computers without the TV's address (router knock, WebRTC), with a stand-in network
node test/hosted.js <titan|vizio> <site>   # a hosted site in old Chromium builds as the TV runs it (../titan/README.md)
```

Checked 2026-11-28:
- the Node test (also in CI), and the built page in today's Chromium against `odp-check --out` on 127.0.0.1: Basic,
  Synced, Interactive, Cinema, Rooms on odp/1.3, the picture through Media Source;
- the page in the Chromium each webOS year ships, headless (`node test/chromium.js <chrome.exe> <odp-check>`, with
  Chromium's own snapshot builds 79.0.3945, 87.0.4280, 94.0.4606, 108.0.5359): no script errors; Basic, Interactive,
  Cinema and Rooms pass on each. Synced needs the picture decoded, and Chromium's own builds have no H.264, so it is
  checked only where H.264 plays (above, and on a TV);
- the .ipk builds with LG's CLI (3.2.6);
- **in LG's own webOS TV Simulators** (LG's TV browser and webOS services: `PalmSystem`, `webOS`, the TV's user agent;
  `node test/webos-sim.js <Simulator.exe> <app folder> <odp-check>`): webOS 6
  (Chrome 79), 22 (87), 23 (94), 24 (108), 25 (120) and 26 (120) all pass Basic, Synced, Interactive, Cinema and Rooms
  on odp/1.3, the picture through Media Source with H.264. The Simulator takes the app folder first, then launch
  parameters as JSON (which reach the app as `PalmSystem.launchParams`), then Chromium switches.

LG's `webOSTV.js` 1.2.13 is in the package (`app/webostv/`, Apache 2.0, from LG's webOS-TV-app-samples): it gives
the TV's address, so the app looks for computers on its network by itself.

Checked again 2026-12-02 after `main.js` became shared (platform.js split out): the Node test, the page in Chromium
79, 87, 94, 108 (as above), and all six webOS Simulators (6, 22-26: Basic, Synced, Interactive, Cinema, Rooms on
odp/1.5).

Checked 2026-12-19, the Magic Remote's pointer (`node test/pointer.js <chrome.exe> <odp-check>`, today's Chrome with
LG's user agent): the settings' lines take the pointer, its clicks and the wheel; a click at rest shows a PIN and one on
the footer opens the settings; while a computer shows, moves, the left button and the wheel reach it as odp input
(`odp-check --out --show` prints them), the middle of the TV at the middle of its picture. While webOS shows the
pointer, OK is left to the click it makes (`cursorStateChange`), so nothing is done twice. The Node test and
test/chromium.js pass as before.

Still to do: VIDAA's packaging (after Hisense's partner intake), and a TV.
