# Omninput Screen for VIZIO TVs (VIZIO OS, SmartCast)

VIZIO OS (formerly SmartCast; VIZIO is Walmart's since 2024) runs on VIZIO TVs and Walmart's onn TVs, in the United
States, Canada and Mexico. A VIZIO app is an HTML5 app that the TV runs from its web address in VIZIO's own Chromium
("Conjure"): it is listed in the TV's apps and opens full screen like any other, with no browser around it.

This is the LG app (`../webtv`) with a VIZIO `app/platform.js`: the same receiver (`tizen/core` as WebAssembly), the
same page and the same connect-out network part (the TV dials the computers running Omninput, odp 1.4 Connect-out,
TCP 54334).

## What VIZIO gives an app (2026-12-02)

VIZIO's developer documentation (developer.vizio.com, platform.vizio.com) is open only to registered partners, and
from Australia CloudFront refuses it outright ("configured to block access from your country"). What follows comes
from partner write-ups and from people who examined VIZIO OS TVs, so it is to be confirmed in VIZIO's own documents
once the partnership exists:

| | |
|---|---|
| Packaging | None: a hosted HTML5 app; VIZIO takes a pre-production and a production URL at registration |
| Engine | Chromium 128 (Conjure 128.1.8) on VIZIO OS 1.8, user agent `... VIZIO SmartCast/1.8.x; ... Chrome/128.0.6613.194 (Conjure/128.1.8)`; older SmartCast firmware runs older Chromium (not published) |
| Media | MSE with H.264, WebAudio, WebSocket, localStorage kept across launches; WebCodecs not established (not used here) |
| Companion library | `http://127.0.0.1:12345/scfs/cl/js/vizio-companion-lib.js`, served by the TV; bind its events before loading it, use it after `VIZIO_LIBRARY_DID_LOAD`; `VIZIO.exitApplication()`, `VIZIO.Chromevox.play(text)` (reading aloud; `VIZIO_TTS_ENABLED` / `_DISABLED`), device id, closed captions, Content Change API |
| Remote | arrows 37-40, OK 13, **Back 8** (some remotes 46), **Exit 27**, Play 415, Pause 19, Stop 413, FF 417, Rewind 412 |
| Certification | the companion library, its events bound after `VIZIO_LIBRARY_DID_LOAD`, reading aloud on every screen, captions and parental controls for video content, start-up times (splash within 10 s, usable by 15 s) |
| Simulator | **None.** A TV in developer mode (VIZIO switches it, by its serial number, through the partner's App Integration Manager), apps launched by URL from VIZIO's launcher page, DevTools at `http://<TV>:9555`. TV Labs (tvlabs.ai) rents SmartCast TVs remotely (paid) |

## How the app fits VIZIO

- `app/platform.js`: loads the companion library as VIZIO asks (events bound first; five seconds at most, so the
  page also runs in a computer's browser); Back at rest leaves the app and the remote's Exit leaves it from anywhere
  (`VIZIO.exitApplication()`); while a computer shows, Back is Escape on the computer and Play/Pause is Space; with
  reading aloud on, the PIN and the screen's state are read (`VIZIO.Chromevox.play`). The screen's first name is
  "VIZIO TV".
- The computers: VIZIO doesn't tell an app the TV's address, so `net.js` tries WebRTC for it, else knocks on the
  router address of the networks homes use most and looks through those that answer; a computer can also be added by
  its address in the settings.

### Plain http, and the one open question

As for Titan OS (../titan/README.md): a page from an `https://` address may not open `ws://` to a computer on the home
network (mixed content: SecurityError, checked in Chromium 112-128), so the site is served over plain `http://`, from
a host name without HSTS (not `.app`/`.dev`, not under `ontiqo.com`).

**But**: stock Chromium 94 and later (128 included) refuse a page from a public `http://` address loading a script
from `127.0.0.1` (Private Network Access; checked in 94, 112, 122, 128). If VIZIO's Conjure keeps that rule, the
companion library won't load into the http-hosted app. The app still finds computers, pairs and shows (WebSockets to
the home network aren't stopped), but without VIZIO's exit call and reading aloud, which VIZIO's certification wants.
VIZIO's other apps are https pages, which may load it. Whether Conjure lets an http app have its library is the first
thing to check on a VIZIO TV (or to ask VIZIO's App Integration Manager). If it doesn't, the way through is `wss://`
from the computers with certificates a TV trusts (a name per computer under an Ontiqo domain pointing at its home
address, issued through an Ontiqo service), so the app can be https: engine and server work outside this repository.

## Building

```
./build.sh          # build/site: the folder to serve (webtv's page with app/platform.js; core.wasm built first)
./build.sh test     # build/site in each Chromium under CHROMIUM_DIR against odp-check --out (below)
```

## What is checked where

`node ../webtv/test/hosted.js vizio build/site [chrome.exe ...]` serves `build/site` from `http://tv.example` (a
public address to Chromium), with a VIZIO OS 1.8 user agent and a stand-in companion library on 127.0.0.1:12345, and
odp-check `--out` as the computer on a home-network address. It reads the PIN, presses keys over DevTools, then presses
Back at rest and Exit. The run lets the library through (`--disable-features=BlockInsecurePrivateNetworkRequests`,
as a TV must for its own library); `STOCK_PNA=1` runs it as stock Chromium does.

| Chromium | Build | H.264 in MSE | Result (2026-12-02) |
|---|---|---|---|
| 84.0.4147 | Chromium snapshot 768952 | no | Basic, Interactive, Cinema, Rooms pass; Synced skipped (no H.264 to decode); PIN read aloud; Back and Exit leave |
| 94.0.4606 | Chromium snapshot | no | the same |
| 112.0.5615 | Chromium snapshot 1109208 | no | the same |
| 122.0.6261 | Chrome for Testing 122.0.6261.128 | yes | **Basic, Synced, Interactive, Cinema, Rooms** pass (odp/1.5); PIN read aloud; Back and Exit leave |
| 128.0.6613 (VIZIO OS 1.8) | Chrome for Testing 128.0.6613.137 | yes | the same |
| 128.0.6613, stock Private Network Access | the same, `STOCK_PNA=1` | yes | Basic, Synced, Interactive, Cinema, Rooms pass; the library doesn't load, so no reading aloud and no `exitApplication` (above) |

Not checked (no simulator exists): the app on a VIZIO TV: whether the library loads into an http app, the real
library's events, the TV's MSE latency and decoder, the remote's real codes, the on-screen keyboard, 4K.

## Submitting

VIZIO has no open store: apps come through a partnership. VIZIO registers the app (a Partner ID, a developer portal
login, the submission form's login), asks for its pre-production and production URLs, and assigns an App Integration
Manager, who switches a TV to developer mode and sends the pre-certification checklist. New apps go through the
submission form; VIZIO certifies them on its TVs.

## Ben's steps

- [ ] Apply to VIZIO for an app partnership (VIZIO's platform partnerships / developer program; from Australia the
      developer site is blocked by country, so the request may need VIZIO's contact form or an email). Ask in it
      whether a screen-sharing receiver app is accepted, and whether an **http** app URL can use the companion
      library.
- [ ] Accept VIZIO's agreements when they come; receive the Partner ID, portal and submission logins (kept in Keys
      and Secrets).
- [ ] Choose the http host name for the site (not `.app`/`.dev`, not under `ontiqo.com`), shared with Titan OS.
- [ ] A VIZIO TV in developer mode for the first run (VIZIO switches it by serial number), or a TV Labs rental.
- [ ] Submit through VIZIO's form once the TV checks pass.

Licence: Mozilla Public License 2.0 (../LICENSE); the Omninput name and logo: ../TRADEMARKS.md.
