// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The pictures on an LG or VIDAA TV: Media Source on a <video> per tile ("picture", "picture1" … "picture3"; odp's
// mse.js), H.264. Whether the TV plays a second picture at once is its own: start() says false when it won't, and
// screen.js shows one computer at a time from then on.
"use strict";

const Player = (() => {
  function create(app) {
    const videos = [0, 1, 2, 3].map((i) => document.getElementById(i ? "picture" + i : "picture"));
    const tiles = videos.map(() => ({ mse: null, size: [1920, 1080], on: false }));
    const playing = () => tiles.filter((t) => t.on).length;
    return {
      start(i, codec, w, h) {
        const t = tiles[i];
        if (!t || codec !== "h264" || !window.MediaSource) return false;
        if (!t.on && playing() > 0 && !MediaSource.isTypeSupported('video/mp4; codecs="avc1.640033"')) return false;
        t.size = [w || 1920, h || 1080];
        try {
          if (!t.mse) t.mse = Mse.create(videos[i], (us) => app.delay(i, us));
        } catch (_) {
          return false;
        }
        t.on = true;
        return true;
      },
      frame(i, data, key, showAtMs, capturedMs) {
        const t = tiles[i];
        if (!t || !t.on || !t.mse) return;
        if (!t.mse.frame(data, showAtMs * 1000, key, t.size[0], t.size[1], capturedMs * 1000)) app.decoderFailed(i);
      },
      stop(i) {
        const t = tiles[i];
        if (!t) return;
        t.on = false;
        if (t.mse) {
          t.mse.stop();
          t.mse = null;
        }
      },
      /** The tiles side by side, in order; the focused one framed when there are several. */
      layout(list) {
        const n = list.length;
        const cols = n <= 1 ? 1 : 2, rows = n <= 2 ? 1 : 2;
        videos.forEach((v) => { v.style.display = "none"; v.classList.remove("focused"); });
        list.forEach((t, k) => {
          const v = videos[t.index];
          v.style.display = "block";
          v.style.left = (100 / cols) * (k % cols) + "%";
          v.style.top = (100 / rows) * Math.floor(k / cols) + "%";
          v.style.width = 100 / cols + "%";
          v.style.height = n === 2 ? "100%" : 100 / rows + "%";
          v.classList.toggle("focused", t.focused);
        });
      },
    };
  }
  return { create };
})();
