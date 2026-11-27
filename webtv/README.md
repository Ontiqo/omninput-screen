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

Checked 2026-11-28: the Node test, and the built page in Chromium against `odp-check --out` on 127.0.0.1 (Basic,
Synced, Interactive, Cinema, Rooms on odp/1.3, the picture through Media Source). Still to do: LG's `webOSTV.js`
library in the package (from LG's SDK), the .ipk, runs in each webOS year's Chromium (webOS 22: 87, 23: 94, 24: 108,
6.x: 79) and VIDAA's (about 111), and LG's webOS TV Simulator.
