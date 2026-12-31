// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The Titan OS part of the page (Philips, JVC, Sharp and other TVs on Titan OS, and Philips 2020-2022 on Saphi): what
// webtv's main.js asks every TV. Titan OS runs the app from its address in the TV's Chromium (84 on 2020-2022, 112 on
// 2023-2024, 122 from 2025); the Titan SDK (sdk.titanos.tv, loaded by the page when the TV can reach it) gives the
// remote's Back key for the brand and reads text aloud.
//
// TvPlatform = { name, param(k), ip(), backs, exits, exit(), confirmExit, sample, usage(e), ready(), speak(text) }
"use strict";

const TvPlatform = (() => {
  const ua = navigator.userAgent;
  // The brand, as the TV's user agent gives it ("(Philips, <model>, wired)"; JVC and Sharp the same way).
  const BRANDS = { philips: "Philips", jvc: "JVC", sharp: "Sharp", aoc: "AOC", hitachi: "Hitachi", telefunken: "Telefunken" };
  const brand = (ua.match(/\((\w+)[,;]/g) || []).map((m) => BRANDS[m.slice(1, -1).toLowerCase()]).filter(Boolean)[0] || "";
  const sdk = () => (window.TitanSDK && typeof window.TitanSDK.deviceInfo === "object" ? window.TitanSDK : null);
  // Back: 8 on Philips and Sharp, 461 on JVC and Vestel-made TVs (Titan's Navigation guide); the SDK says which.
  const backs = [8, 461];
  let tts = false;

  return {
    name: brand ? brand + " TV" : "TV",
    param: (k) => new URLSearchParams(location.search).get(k),
    // Titan OS doesn't give apps the TV's address: WebRTC may, else the networks homes use most are tried.
    ip: () => Promise.resolve(0),
    backs,
    exits: [],
    exit() {
      try {
        if (typeof window.SmartTvA_API !== "undefined" && window.SmartTvA_API.exit) window.SmartTvA_API.exit();
        else window.close();
      } catch (_) {}
    },
    // Titan's rule: Back on an app's main screen asks before leaving.
    confirmExit: true,
    // "Try it without a computer": Titan's testers may not install Omninput on their computers.
    sample: "sample.bin",
    /** Back while a computer shows is Escape there (Philips sends it as Backspace, 8); play/pause is Space. */
    usage(e) {
      if (backs.includes(e.keyCode)) return 0x29;
      if (e.keyCode === 179) return 0x2c;
      return 0;
    },
    async ready() {
      // The SDK's script (index.html, async): its load or failure, two seconds at most.
      const tag = document.getElementById("titansdk");
      if (tag && !sdk()) {
        await new Promise((r) => {
          tag.addEventListener("load", r);
          tag.addEventListener("error", r);
          setTimeout(r, 2000);
        });
      }
      const s = sdk();
      if (!s) return;
      try {
        const codes = await Promise.race([s.deviceInfo.getKeyCodes(), new Promise((r) => setTimeout(() => r(null), 2000))]);
        const back = codes && codes.BACK && codes.BACK.keyCode;
        if (back && !backs.includes(back)) backs.push(back);
      } catch (_) {}
      try { tts = !!(s.accessibility && (await s.accessibility.isTTSSupported())); } catch (_) {}
    },
    speak(text) {
      const s = sdk();
      if (!tts || !s) return;
      try { s.accessibility.stopSpeaking(); s.accessibility.startSpeaking(text); } catch (_) {}
    },
  };
})();
