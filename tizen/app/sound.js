// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The cast's sound: 16-bit PCM, 48 kHz stereo, 10 ms a frame, each frame played at its time on the shared clock
// through Web Audio (as odp's web receiver plays it).
"use strict";

const Sound = (() => {
  let ctx = null, next = 0;
  function context() {
    if (!ctx) {
      const A = window.AudioContext || window.webkitAudioContext;
      if (!A) return null;
      ctx = new A({ sampleRate: 48000 });
    }
    if (ctx.state !== "running" && ctx.resume) ctx.resume();
    return ctx;
  }
  return {
    push(pcm, playAtMs) {
      const a = context();
      if (!a) return;
      const n = pcm.length / 4;
      const buf = a.createBuffer(2, n, 48000);
      const l = buf.getChannelData(0), r = buf.getChannelData(1);
      const dv = new DataView(pcm.buffer, pcm.byteOffset, pcm.length);
      for (let i = 0; i < n; i++) {
        l[i] = dv.getInt16(i * 4, true) / 32768;
        r[i] = dv.getInt16(i * 4 + 2, true) / 32768;
      }
      const ahead = playAtMs > 0 ? (playAtMs - Date.now()) / 1000 : 0.04;
      if (ahead < -0.1) return; // too late to be in step
      let when = a.currentTime + Math.max(ahead, 0);
      if (when < next && next - when < 0.05) when = next; // back to back, no clicks
      const src = a.createBufferSource();
      src.buffer = buf;
      src.connect(a.destination);
      src.start(when);
      next = when + n / 48000;
    },
    stop() {
      next = 0;
    },
  };
})();
