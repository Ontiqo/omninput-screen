// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The LG (webOS) and Hisense (VIDAA) part of the page: what main.js asks every TV (titan/ and vizio/ have their own).
//
// TvPlatform = { pointer, name, param(k), ip(), backs, exits, exit(), confirmExit, usage(e), ready(), speak(text) }
"use strict";

const TvPlatform = (() => {
  // LG's own browser says "Web0S" (webOSTV.js, shipped in the package, defines webOS anywhere).
  const lg = /Web0S|webOS/.test(navigator.userAgent) && !!(window.webOS && window.webOS.service);
  // A check's options: from the address (?pair, ?computer=…, ?nopicture) or, on webOS, its launch parameters
  // (ares-launch -p '{"pair":true}', the TV Simulator's second argument).
  let launch = {};
  try { launch = JSON.parse((window.PalmSystem && window.PalmSystem.launchParams) || "{}") || {}; } catch (_) {}

  return {
    /** The remote has a pointer (LG's Magic Remote): clicks, moves and the wheel work the screen and the computer. */
    pointer: lg,
    name: lg ? "LG TV" : /VIDAA|Hisense/i.test(navigator.userAgent) ? "Hisense TV" : "TV",
    param: (k) => (k in launch ? String(launch[k]) : new URLSearchParams(location.search).get(k)),
    /** This TV's address, to look for computers on its network: LG's connection manager says it (0: unknown). */
    ip() {
      return new Promise((resolve) => {
        if (!lg) return resolve(0);
        const done = setTimeout(() => resolve(0), 3000);
        try {
          webOS.service.request("luna://com.palm.connectionmanager", {
            method: "getStatus",
            onSuccess: (r) => {
              clearTimeout(done);
              const a = (r.wired && r.wired.ipAddress) || (r.wifi && r.wifi.ipAddress) || "";
              resolve(/^\d+\.\d+\.\d+\.\d+$/.test(a) ? a.split(".").reduce((x, y) => x * 256 + Number(y), 0) >>> 0 : 0);
            },
            onFailure: () => { clearTimeout(done); resolve(0); },
          });
        } catch (_) {
          clearTimeout(done);
          resolve(0);
        }
      });
    },
    /** Back on the remote (LG 461, Samsung 10009) and on a keyboard (Escape, Backspace). */
    backs: [461, 10009, 27, 8],
    /** Keys that leave the app at once (none here: Back at rest does). */
    exits: [],
    exit() { try { if (lg) webOS.platformBack(); else window.close(); } catch (_) {} },
    confirmExit: false,
  };
})();
