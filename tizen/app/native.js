// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The TV's parts for screen.js: its sockets and its player, from the native module (native/screen_native.cpp, built
// with Samsung's Emscripten into tv.js, tv.wasm and tv.worker.js), and a Media Source player where the TV has no
// WASM Player.
"use strict";

const Native = (() => {
  let handlers = null;
  let ready = null;
  const onPlayerEvents = [];

  // Emscripten reads this object when tv.js loads.
  window.Module = {
    onNativeReady() { if (ready) ready(); },
    // A batch from the network thread: records of kind, conn, a, b, length, bytes.
    onNet(ptr, len) {
      const b = Module.HEAPU8.slice(ptr, ptr + len);
      const dv = new DataView(b.buffer);
      const text = (u8) => new TextDecoder().decode(u8);
      for (let i = 0; i + 17 <= b.length;) {
        const kind = b[i], conn = dv.getUint32(i + 1, true), a = dv.getUint32(i + 5, true), c = dv.getUint32(i + 9, true);
        const n = dv.getUint32(i + 13, true), data = b.subarray(i + 17, i + 17 + n);
        i += 17 + n;
        if (!handlers) continue;
        switch (kind) {
          case 1: handlers.listening(a, c); break;
          case 2: handlers.accepted(conn, text(data), a); break;
          case 3: handlers.control(conn, data); break;
          case 4: handlers.media(conn, data); break;
          case 5: handlers.closed(conn); break;
          case 6: handlers.mdns(data, a, c); break;
          case 7: handlers.problem(text(data)); break;
          case 8: if (!a) console.warn("mDNS: couldn't join 224.0.0.251:5353; computers find this screen by its address"); break;
        }
      }
    },
    onPlayer(what, index, value) { onPlayerEvents.forEach((f) => f(what, index, value)); },
    print: (t) => console.log(t),
    printErr: (t) => console.warn(t),
  };

  function withBytes(bytes, fn) {
    const p = Module._np_alloc(bytes.length);
    Module.HEAPU8.set(bytes, p);
    try { fn(p, bytes.length); } finally { Module._np_free(p); }
  }

  /** Loads tv.js; resolves once its main has run. */
  function load() {
    return new Promise((resolve, reject) => {
      ready = resolve;
      const s = document.createElement("script");
      s.src = "tv.js";
      s.onerror = () => reject(new Error("tv.js didn't load"));
      document.body.appendChild(s);
    });
  }

  const net = {
    start(h) { handlers = h; Module._np_start(); },
    send: (conn, b) => withBytes(b, (p, n) => Module._np_send(conn, p, n)),
    sendMedia: (conn, b) => withBytes(b, (p, n) => Module._np_send_media(conn, p, n)),
    close: (conn) => Module._np_close(conn),
    sendMdns: (ip, port, b) => withBytes(b, (p, n) => Module._np_send_mdns(ip >>> 0, port, p, n)),
  };

  /**
   * The pictures, one player per tile (<video id="picture">, "picture1" … "picture3"): the WASM Player (lowest latency
   * the TV has) when there is one, else Media Source on the same <video> (H.264 only, more delay). Whether the TV
   * plays a second picture at once is its own: start() says false when it won't. `app` gets each tile's delay and its
   * decoder's failures.
   */
  function player(app) {
    const level = Module._np_player_level();
    const videos = [0, 1, 2, 3].map((i) => document.getElementById(i ? "picture" + i : "picture"));
    const tiles = videos.map(() => ({ mse: null, size: [1920, 1080], on: false }));
    onPlayerEvents.push((what, index, value) => {
      // 3: the player wants a key frame (after its track opened again, or a frame it couldn't take).
      if (what === 3) app.decoderFailed(index);
      if (what === 4) console.warn("WASM Player error", index, value);
    });
    return {
      level,
      start(i, codec, w, h) {
        const t = tiles[i];
        if (!t) return false;
        t.on = true;
        t.size = [w || 1920, h || 1080];
        if (level > 0) {
          const name = new TextEncoder().encode(codec + "\0");
          let r = -1;
          withBytes(name, (p) => { r = Module._np_player_start(i, p, t.size[0], t.size[1], 60); });
          if (r === 0) return true;
          // A second picture the TV won't play with the WASM Player: Media Source is no likelier to; say no.
          if (tiles.some((o, j) => j !== i && o.on)) { t.on = false; return false; }
        }
        if (codec !== "h264" || !window.MediaSource) { t.on = false; return false; }
        if (!t.mse) t.mse = Mse.create(videos[i], (us) => app.delay(i, us));
        return true;
      },
      frame(i, data, key, showAtMs, capturedMs) {
        const t = tiles[i];
        if (!t || !t.on) return;
        if (t.mse) {
          if (!t.mse.frame(data, showAtMs * 1000, key, t.size[0], t.size[1], capturedMs * 1000)) app.decoderFailed(i);
          return;
        }
        const go = () => {
          withBytes(data, (p, n) => Module._np_player_frame(i, p, n, key ? 1 : 0));
          // From capture to the player (its decoding, a frame or so, comes on top).
          if (capturedMs > 0) app.delay(i, (Date.now() - capturedMs) * 1000);
        };
        // At its time on the shared clock (when the group waits for sound); late frames at once.
        const wait = showAtMs - Date.now();
        if (showAtMs > 0 && wait > 2 && wait < 1000) setTimeout(go, wait);
        else go();
      },
      /** The tile's computer stopped: its player goes (its decoder is free for the next). */
      stop(i) {
        const t = tiles[i];
        if (!t) return;
        t.on = false;
        if (t.mse) { t.mse.stop(); t.mse = null; }
        else if (level > 0) Module._np_player_close(i);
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

  return { load, net, player };
})();
