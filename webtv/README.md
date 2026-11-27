# Omninput Screen for LG (webOS) and Hisense (VIDAA) TVs

A TV web app: these TVs' apps can only make outgoing connections (no listening sockets, no UDP, no mDNS), so this
screen **dials the computers** (odp 1.4 Connect-out): it keeps a WebSocket open to each computer running Omninput
(TCP 54334), and each connection a computer wants (pairing, a cast) comes over a WebSocket of its own. To Omninput it is
an ordinary screen (odp's `odp-out` bridge in the engine).

It is the Samsung app with another network part: `tizen/core` (the receiver, as WebAssembly: several computers side
by side, meeting rooms, controllers, the PIN) and `tizen/app`'s screen logic, resting screen, settings, remote keys and
sound, plus here:

- `app/net.js`: connect-out (lobby and dials over WebSockets). Finds computers by trying the TV's own network on 54334
  (LG says the TV's address) and by addresses typed in the settings ("Add a computer by its address").
- `app/player.js`: Media Source pictures (H.264), one `<video>` per computer side by side.
- `app/main.js`: LG and VIDAA start-up, the remote (Back is 461 on LG), game controllers.

```
./build.sh          # build/app (and build/*.ipk with LG's CLI: npm install -g @webos-tools/cli)
./build.sh test     # the logic in Node against odp-check --out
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
  `node test/webos-sim.js <Simulator.exe> <app folder> <odp-check>`, run on the Lenovo laptop over SSH): webOS 6
  (Chrome 79), 22 (87), 23 (94), 24 (108), 25 (120) and 26 (120) all pass Basic, Synced, Interactive, Cinema and Rooms
  on odp/1.3, the picture through Media Source with H.264. The Simulator takes the app folder first, then launch
  parameters as JSON (which reach the app as `PalmSystem.launchParams`), then Chromium switches.

LG's `webOSTV.js` 1.2.13 is in the package (`app/webostv/`, Apache 2.0, from LG's webOS-TV-app-samples): it gives
the TV's address, so the app looks for computers on its network by itself.

Still to do: VIDAA's packaging (after Hisense's partner intake), and a TV.
