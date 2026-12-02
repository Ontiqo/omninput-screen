// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The VIZIO OS (SmartCast) part of the page: what webtv's main.js asks every TV. VIZIO runs the app from its address
// in the TV's Chromium (Conjure; Chromium 128 on VIZIO OS 1.8). VIZIO's companion library, which the TV serves to its
// apps on 127.0.0.1:12345, gives the exit call and reading aloud (ChromeVox); VIZIO asks apps to bind its events
// before loading it, and to use it only after VIZIO_LIBRARY_DID_LOAD.
//
// TvPlatform = { name, param(k), ip(), backs, exits, exit(), confirmExit, usage(e), ready(), speak(text) }
"use strict";

const TvPlatform = (() => {
  const LIBRARY = "http://127.0.0.1:12345/scfs/cl/js/vizio-companion-lib.js";
  let loaded = !!window.VIZIO, tts = false;
  const vizio = () => (loaded && window.VIZIO) || null;
  // Bound before the library loads, as VIZIO asks.
  const ready = new Promise((resolve) => {
    document.addEventListener("VIZIO_LIBRARY_DID_LOAD", () => { loaded = true; resolve(); }, { once: true });
    document.addEventListener("VIZIO_TTS_ENABLED", () => { tts = true; });
    document.addEventListener("VIZIO_TTS_DISABLED", () => { tts = false; });
    if (loaded) return resolve();
    const s = document.createElement("script");
    s.src = LIBRARY;
    s.onerror = () => resolve();
    document.head.appendChild(s);
    // Not a VIZIO TV (a computer's browser, a check): on without the library after five seconds.
    setTimeout(resolve, 5000);
  });

  return {
    name: "VIZIO TV",
    param: (k) => new URLSearchParams(location.search).get(k),
    // VIZIO doesn't give apps the TV's address: WebRTC may, else the networks homes use most are tried.
    ip: () => Promise.resolve(0),
    // Back is 8 (some remotes 46); the Exit key (27) leaves the app from anywhere.
    backs: [8, 46],
    exits: [27],
    exit() {
      try {
        const v = vizio();
        if (v && v.exitApplication) v.exitApplication();
        else window.close();
      } catch (_) {}
    },
    confirmExit: false,
    /** Back while a computer shows is Escape there; play and pause are Space. */
    usage(e) {
      if (e.keyCode === 8 || e.keyCode === 46) return 0x29;
      if (e.keyCode === 415 || e.keyCode === 19 || e.keyCode === 179) return 0x2c;
      return 0;
    },
    // The library says the reading-aloud setting by its events (VIZIO_TTS_ENABLED, _DISABLED), at load and on change.
    ready: () => ready,
    speak(text) {
      const v = vizio();
      if (!tts || !v || !v.Chromevox) return;
      try { v.Chromevox.play(text); } catch (_) {}
    },
  };
})();
