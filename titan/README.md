# Omninput Screen for Titan OS TVs (Philips, JVC, Sharp and others)

Titan OS (Titan OS S.L., Barcelona) runs on most Philips TVs from 2024 and on JVC, Sharp and other brands' TVs from
2025; Philips TVs from 2020-2022 run Saphi, which Titan OS maintains and which takes the same apps. A Titan OS app is
an HTML5 app that Titan OS runs from its web address: it is installed from the TV's app list and opens full screen like
any other app, with no browser around it.

This is the LG app (`../webtv`) with a Titan OS `app/platform.js`: the same receiver (`tizen/core` as WebAssembly), the
same page (resting screen, settings, remote, sound, Media Source pictures) and the same connect-out network part: the TV
dials the computers running Omninput (odp 1.4 Connect-out, TCP 54334), because a web app can't listen.

## What Titan OS gives an app (from docs.titanos.tv, 2026-12-02)

| | |
|---|---|
| Packaging | None: a hosted HTML5 app, given to Titan OS as a URL (a test URL, then the production URL) |
| Engine | Chromium 84 (Philips 2020-2022, Saphi), Chrome 112 (Philips 2023-2024), Chromium 122 (Philips, JVC, Sharp 2025-2026); user agent carries `TitanOS/` (Saphi: `SmartTvA/` or `WhaleTV/`) |
| Media | MSE with H.264 (DASH and HLS players are listed for every model); AAC, E-AC-3, Opus; WebAudio and WebSocket (`Capability.supportWebSocket`); WebCodecs not listed (not used here) |
| Remote | Enter 13, arrows 37-40, 0-9 48-57, **Back 8 on Philips and Sharp, 461 on JVC** (`TitanSDK.deviceInfo.getKeyCodes()` says which), Play 415, Pause 19, Play/Pause 179, Stop 413, FF 417, Rewind 412, Channel up/down 33/34 (PageUp/PageDown), colours 403-406. Settings, Source, Ambilight and branded keys stay with the TV |
| Rules | Back on the app's main screen asks before leaving ("Do you want to exit?"), then `SmartTvA_API.exit()`; Back pressed repeatedly always reaches the main screen |
| Storage | localStorage persists across power cycles (per origin) |
| SDK | `https://sdk.titanos.tv/sdk/sdk.js` (global `TitanSDK`): device info, key codes, text to speech, text magnification |
| Simulator | **None** ("Titan OS does not provide an emulator/simulator solution", FAQ). Testing is on a real TV with the DevView app, after the Partner Portal grants DevView access |
| Debugging | DevView's "Enable Debug Mode", then `chrome://inspect` to the TV's address on 9222 or 7001 (Vestel-made TVs: 4725) |

## How the app fits Titan OS

- `app/platform.js`: the brand from the user agent ("Philips TV", "JVC TV" ...; the screen's first name); Back is 8 and
  461, plus whatever the SDK's `getKeyCodes()` says; Back at rest asks **Leave Omninput Screen?** (Leave / Stay, OK
  chooses, Back stays), and Leave calls `SmartTvA_API.exit()`; while a computer shows, Back is Escape on the computer
  and Play/Pause (179) is Space, as on the other screen apps; where the TV reads the screen aloud (Titan SDK
  `accessibility.isTTSSupported()`), the PIN and the screen's state are read aloud.
- One thing for Titan's QA to hear first: while a computer shows, Back is that computer's Escape, so Back alone
  doesn't return to the main screen; the picture leaves when the computer stops showing (as on every other Omninput
  screen app). Titan's rule that Back always leads home is written for media apps.
- `app/head.html`: the Titan SDK's script tag (async), placed where LG's `webOSTV.js` goes.
- The computers: Titan OS doesn't tell an app the TV's address, so `net.js` tries WebRTC for it, else knocks on the
  router address (.1 and .254) of the networks home routers use most (192.168.1, 192.168.0, 192.168.178 for Fritz!Box,
  192.168.68 for Deco, 10.0.0 ...) and looks through the networks that answer; a computer can also be added by its
  address in the settings.
- **Try it without a computer** (2027-01-01): Right on the resting screen, or the line in the settings, shows a sample
  computer with sound (`../webtv/app/sample.js`; its pictures from `../webtv/sample/make.py`). Its frames and sound go
  through the same player as a real computer's, and the arrows, OK and Back work in it. It ends when a computer starts
  showing or asks for a PIN. Titan's testers may not install Omninput on their computers. A TV's app has it when its
  `platform.js` names `sample.bin`; VIZIO's and LG's don't.
- The site's files carry their content's hash in their addresses (`?v=`), so a TV never runs an old file after an
  update.

### The site must be served over plain http (not https)

A page from an `https://` address may not open `ws://` connections (mixed content), and the computers on the home
network speak plain `ws://` (they have no certificate a TV would trust). Checked in Chromium 112, 122 and 128: from
an https page `new WebSocket("ws://<LAN address>")` throws SecurityError. From an `http://` page on the internet,
`ws://` to a home-network address opens in every version checked (84, 94, 112, 122, 128), Private Network Access
notwithstanding (it stops fetch and script loads from a public http page to the home network in 94-122, not
WebSockets). `test/hosted.js` runs the app exactly so.

So the site needs a host name that:
- serves the folder over `http://` without redirecting to https;
- is not under HSTS: **not** a `.app` or `.dev` domain (the whole TLD is preloaded HSTS), and **not** under
  `ontiqo.com` (it sends `Strict-Transport-Security: ...; includeSubDomains`);
- here `http://titan.omninput.tv/` (below). The page fetches only its own files and Titan's SDK.

The other way would be `wss://` from the computers with certificates a TV trusts (a name per computer under an
Ontiqo domain pointing at its home address, its certificate issued through an Ontiqo service), which is engine and
server work outside this repository.

## Where it is served: http://titan.omninput.tv/

`omninput.tv` (Cloudflare Registrar, bought 2026-12-02) is the TV apps' own domain, kept plain http:
- the site is a Cloudflare **Worker with static assets only**, `omninput-titan` (`wrangler.toml` here: `build/site`, no
  workers.dev address), on the custom domain `titan.omninput.tv` (attached once by API: `PUT
  /accounts/<id>/workers/domains`). Not Pages: Pages sends http to https, on its own addresses and on custom domains;
- zone settings: Always Use HTTPS **off**, Automatic HTTPS Rewrites **off**, HSTS **off**;
- **Universal SSL off** for the whole zone (2026-12-24; SSL/TLS, Edge Certificates, or `PATCH
  /zones/<id>/ssl/universal/settings {"enabled": false}`). While it is on, Cloudflare publishes an HTTPS (type 65) DNS
  record for the name. Chromium reads it and opens http as https by itself, the rule below sends it back, and the page
  ends in ERR_TOO_MANY_REDIRECTS: a blank screen on a TV. Leave it off;
- a redirect rule sends any `https://` request back to `http://` (302, path and query kept), for an address typed or
  linked as https;
- `_headers` (written by the build): `index.html` is always asked for again, the other files keep (their addresses
  carry their hash).

Deploy (from this folder; the account token from `Keys and Secrets\Cloudflare.txt`, through Omninput's `tools/cf.mjs`,
which prints no secret):

```
./build.sh
node ../../Omninput/tools/cf.mjs -- npx --yes wrangler@4 deploy
rm -rf .wrangler
curl -sI http://titan.omninput.tv/     # 200, no Location, no Strict-Transport-Security
```

## Building

```
./build.sh          # build/site: the folder to serve (webtv's page with app/platform.js; core.wasm built first)
./build.sh test     # build/site in each Chromium under CHROMIUM_DIR against odp-check --out (below)
python ../tools/make-titan-assets.py   # assets/: the store pictures (icon 1024, store icon 960 x 540, logo, background)
```

Needs what `../webtv` needs (Rust with wasm32-unknown-unknown, Python, Node 22 or later, odp beside this repository).

## What is checked where

`node ../webtv/test/hosted.js titan build/site [chrome.exe ...]` serves `build/site` as the TV loads it (from
`http://tv.example`, a public address to Chromium), with Titan's user agent (Philips 2025) and stand-ins for
`SmartTvA_API` and the Titan SDK, and odp-check `--out` as the computer on a home-network address
(`--ip-address-space-overrides`). It reads the PIN, presses keys over DevTools, and after the check presses Back at
rest and OK.

| Chromium | Build | H.264 in MSE | Result (2026-12-02) |
|---|---|---|---|
| 84.0.4147 (Philips 2020-2022) | Chromium snapshot 768952 | no | Basic, Interactive, Cinema, Rooms pass; Synced skipped (no H.264 to decode); PIN read aloud; Back asks, OK leaves |
| 112.0.5615 (Philips 2023-2024) | Chromium snapshot 1109208 | no | the same |
| 122.0.6261 (2025-2026) | Chrome for Testing 122.0.6261.128 | yes | **Basic, Synced, Interactive, Cinema, Rooms** pass (odp/1.5); PIN read aloud; Back asks, OK leaves |
| 128.0.6613 | Chrome for Testing 128.0.6613.137 | yes | the same |

Also: `node ../webtv/test/net.js` (finding computers without the TV's address: the router knock, the networks looked
through, WebRTC's address), `../webtv/build.sh test` (the logic in Node), and the shared page in LG's webOS
Simulators (Chrome 79-120 with H.264: Synced passes there with the same player and receiver; ../webtv/README.md).

The same runs against the deployed site, as a TV loads it (`EDGE_IP=<Cloudflare address> node
../webtv/test/hosted.js titan http://titan.omninput.tv/ <chrome.exe ...>`; EDGE_IP only while the new name hadn't reached
every resolver), 2026-12-02: the page from `http://titan.omninput.tv/` (not a secure context, as wanted) in Chromium
84, 112, 122, 128 gives the same results as the table above.
One run in 84 missed one `media.nack` (VIZIO, odp-check's packet-loss step; the next run passed): a timing flake of
the check over a real internet page load, not seen otherwise.

Found on the way: before the https-to-http rule, Chrome 128 opened `http://...` as **https** by itself
(HTTPS-Upgrades, since Chrome 115, when the https address answers), which would have stopped `ws://` to the home
network. The rule answered that upgrade, but not the one Chromium makes from the HTTPS DNS record.

**The redirect loop (found 2026-12-24).** Titan's QA saw a blank screen on all 21 TVs: the TV's log shows http opened as
https because of DNS ("Non-Authoritative-Reason: DNS"), the rule sending it back, and ERR_TOO_MANY_REDIRECTS.
Reproduced in Chromium 122 and 128 here for both TV addresses. The runs above missed it because `EDGE_IP` maps the
name, which hides DNS records. Fixed by turning Universal SSL off (above): the zone's name servers give no HTTPS record
any more, and both addresses open in Chromium 84, 112, 122 and 128 over ordinary DNS. After any change to the zone, run
`python webtv/test/live-address.py <chrome.exe ...>`.

Not checked (no simulator exists): the app on a Titan OS TV: the TV's own MSE latency and decoder, whether the TV's
browser (Opera-based on 2020-2022) applies any rule beyond stock Chromium's to `ws://` from an http page, the real
Titan SDK, the on-screen keyboard in the settings' text fields, 4K. These need a TV with DevView (Ben's steps).

**What is live (2027-01-01):** the build of 19 December with "Try it without a computer" added. The sound player of 22
December (`tizen/app/sound.js`) isn't live yet.

## Submitting

1. Deploy `build/site` to `http://titan.omninput.tv/` (above); that is the test URL (and, once it passes, the production URL).
2. Titan OS Partner Portal (partners.titanos.tv): **Add new app** with the test URL, the description, and the assets
   in `assets/`; nothing to log in to or pay for in the app; DRM none.
3. Titan's QA: an intake test (playback, keys), then a full QA (2-4 weeks); reports come back through the portal.
4. The production URL for a last check; then the business terms with Titan OS's business development (bd@titanos.tv).
5. Updates: small fixes go straight to the site; changes to playback, keys or navigation go back to QA as "Add new
   version".

## Ben's steps

- [x] Create the Titan OS Partner Portal account (partners.titanos.tv) for Ontiqo; organisation name and VAT/ABN.
- [ ] In the portal, ask for **DevView access** (needed to run the app on a TV before launch).
- [ ] Ask Titan's app onboarding (apponboarding@titanos.tv) to confirm an **http** app URL is accepted, and whether
      a sample TV can be lent (the FAQ says "depending on the partnership").
- [x] Submit the app (2026-12-19; Add new app) with the test URL and `assets/`; agree the terms with bd@titanos.tv.
- [ ] For a first run on a TV: a Philips TV from 2023 on (or any Titan OS TV) with DevView paired to the account.

Licence: Mozilla Public License 2.0 (../LICENSE); the Omninput name and logo: ../TRADEMARKS.md.

`SLOW_TV=600 node ../webtv/test/hosted.js titan build/site` runs the page against a player like a 2025 Philips's: it refuses
speeds near 1 and takes that many milliseconds over each jump (Titan's testers, 1 January 2027: the picture stopped for good).
