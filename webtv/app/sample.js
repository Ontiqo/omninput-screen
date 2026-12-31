// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// "Try it without a computer": a sample computer's screen, played as a real one's is: H.264 frames through the same
// player and sound through the same Sound, each due at its time. The remote's arrows, OK and Back work in it: the
// sample's screens are short loops (../sample/draw.js, made by ../sample/make.py), and a key moves to another loop at
// once, as a key frame. For someone who has no computer with Omninput at hand (a TV maker's tester).
//
// sample.bin: u32 (little-endian) length of the JSON that follows, the JSON { w, h, fps, codec, clips: [[frame sizes]] },
// then the frames (Annex B, each clip's first a key frame). Clips 0..3: the desktop with that app chosen; 4..7: it open.
"use strict";

const Sample = (() => {
  const LEAD_MS = 150, APPS = 4, RATE = 48000;

  /** Where a key goes from `at` (a clip): another clip, the same one, or -1 for the end. `back`: it's Back. */
  function next(at, code, back) {
    if (back) return at >= APPS ? at - APPS : -1;
    if (at >= APPS) return at;
    if (code === 13) return at + APPS;
    if (code === 37 || code === 39) return at ^ 1;
    if (code === 38 || code === 40) return at ^ 2;
    return at;
  }

  /** Eight seconds of quiet music, 16-bit stereo: it loops without a gap. */
  function music() {
    const n = RATE * 8, mix = new Float32Array(n);
    const notes = [0, 7, 12, 16, 19, 16, 12, 7, -3, 4, 9, 12, 16, 12, 9, 4, -7, 0, 5, 9, 12, 9, 5, 0, -5, 2, 7, 11, 14, 11, 7, 2];
    notes.forEach((semi, k) => {
      const f = 261.63 * Math.pow(2, semi / 12), from = k * RATE / 4;
      for (let i = 0; i < RATE * 1.2; i++) {
        const t = i / RATE, a = Math.min(1, t / 0.008) * Math.exp(-4 * t);
        mix[(from + i) % n] += a * (Math.sin(2 * Math.PI * f * t) + 0.3 * Math.sin(4 * Math.PI * f * t));
      }
    });
    const pcm = new Uint8Array(n * 4), dv = new DataView(pcm.buffer);
    for (let i = 0; i < n; i++) {
      const v = Math.round(Math.max(-1, Math.min(1, mix[i] * 0.14)) * 32767);
      dv.setInt16(i * 4, v, true);
      dv.setInt16(i * 4 + 2, v, true);
    }
    return pcm;
  }

  function parse(buffer) {
    const dv = new DataView(buffer), len = dv.getUint32(0, true);
    const head = JSON.parse(new TextDecoder().decode(new Uint8Array(buffer, 4, len)));
    let at = 4 + len;
    head.clips = head.clips.map((sizes) => sizes.map((n) => { const f = new Uint8Array(buffer, at, n); at += n; return f; }));
    return head;
  }

  /** `parts`: { player, sound, url, showing(on), problem(text) }. */
  function create(parts) {
    const { player, sound } = parts;
    let data = null, loading = false, wanted = false, timer = 0, tune = null;
    let clip = 0, frame = 0, due = 0, heard = 0;

    function pump() {
      const now = Date.now(), step = 1000 / data.fps, chunk = Math.round(RATE / data.fps) * 4;
      if (due < now - 500) due = now + LEAD_MS; // the TV was busy or asleep
      while (due < now + LEAD_MS) {
        const frames = data.clips[clip];
        player.frame(0, frames[frame], frame === 0, due, 0);
        sound.push(tune.subarray(heard, heard + chunk), due);
        frame = (frame + 1) % frames.length;
        heard = (heard + chunk) % tune.length;
        due += step;
      }
    }

    function begin() {
      const plays = window.MediaSource && MediaSource.isTypeSupported('video/mp4; codecs="' + data.codec + '"');
      if (!plays || !player.start(0, "h264", data.w, data.h)) {
        wanted = false;
        parts.problem("This TV couldn't play the sample's picture (H.264).");
        return;
      }
      tune = tune || music();
      clip = frame = heard = 0;
      due = Date.now() + LEAD_MS;
      parts.showing(true);
      player.layout([{ index: 0, focused: false }]);
      timer = setInterval(pump, 30);
      pump();
    }

    const sample = {
      on: () => timer !== 0,
      /** Which of its screens shows (0..7), or -1. */
      at: () => (timer ? clip : -1),
      start() {
        if (timer || wanted) return;
        wanted = true;
        if (data) { begin(); return; }
        if (loading) return;
        loading = true;
        const x = new XMLHttpRequest();
        const failed = () => { loading = wanted = false; parts.problem("The sample didn't load. Check this TV's internet connection."); };
        x.open("GET", parts.url);
        x.responseType = "arraybuffer";
        x.onload = () => {
          if (x.status !== 200 && x.status !== 0) { failed(); return; }
          try { data = parse(x.response); } catch (_) { failed(); return; }
          loading = false;
          if (wanted) begin();
        };
        x.onerror = failed;
        x.send();
      },
      stop() {
        wanted = false;
        if (!timer) return;
        clearInterval(timer);
        timer = 0;
        sound.stop();
        player.stop(0);
        player.layout([]);
        parts.showing(false);
      },
      key(code, back) {
        const to = next(clip, code, back);
        if (to < 0) sample.stop();
        else if (to !== clip) { clip = to; frame = 0; }
      },
    };
    return sample;
  }

  return { create, next, parse, music };
})();
if (typeof module !== "undefined" && module.exports) module.exports = Sample;
