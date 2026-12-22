// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The screen's logic, between the receiver (core.wasm: odp's web receiver for each computer, Rust) and the TV (its
// sockets and players, its page). It knows nothing of Tizen: main.js gives it the TV's parts, and test/harness.js
// gives it Node's, so the same code is checked against odp-check on a computer.
//
// The parts it is given:
//   net:     start(handlers), send(conn, bytes), sendMedia(conn, bytes), close(conn), sendMdns(ip, port, bytes)
//            handlers: listening(port, ip), accepted(conn, from, udpPort), control(conn, bytes), media(conn, bytes),
//                      closed(conn), mdns(bytes, ip, port), problem(text)
//   ui:      name(text), pin(pin or null), address(text), problem(text or null), showing(on), wake(), room(on), and
//            started(), closeHere() for the panel over a picture (not needed)
//   player:  one per tile, by index 0..3: start(i, codec, w, h) -> true if it can play, frame(i, bytes, key, showAtMs,
//            capturedMs) (times on this TV's clock, 0 when not yet known: it shows each at its time), stop(i),
//            layout([{ index, focused }]) (the tiles in order, side by side); each reports its delay from capture to
//            picture through app.delay(i, us) and a frame it couldn't take through app.decoderFailed(i)
//   sound:   push(pcm, playAtMs), stop()
//   storage: get(key), set(key, value)
"use strict";

(function (root) {
  // How long something said on the resting screen stays (it also goes once a computer pairs or shows).
  const SAID_MS = 60000;
  const TILES = 4;

  /** core.wasm's exports, with its output records turned into calls on `out`. */
  function Core(wasm, out) {
    const mem = () => new Uint8Array(wasm.memory.buffer);
    const enc = new TextEncoder();
    const dec = new TextDecoder();

    function put(bytes) {
      const p = wasm.tz_alloc(bytes.length);
      mem().set(bytes, p);
      return [p, bytes.length];
    }

    function drain() {
      const p = wasm.tz_out(), n = wasm.tz_out_len();
      const o = mem().slice(p, p + n);
      const dv = new DataView(o.buffer);
      for (let i = 0; i + 5 <= o.length;) {
        const kind = o[i], len = dv.getUint32(i + 1, true), at = i + 5, b = o.subarray(at, at + len);
        i = at + len;
        const u32 = (k) => dv.getUint32(at + k, true);
        const i64 = (k) => Number(dv.getBigInt64(at + k, true));
        switch (kind) {
          case 0: out.send(u32(0), b.subarray(4)); break;
          case 1: out.media(u32(0), b.subarray(4)); break;
          case 2: out.event(JSON.parse(dec.decode(b))); break;
          case 3: out.frame(u32(17), b.subarray(21), i64(0) / 1000, b[8] === 1, i64(9) / 1000); break;
          case 4: out.audio(b.subarray(8), i64(0) / 1000); break;
          case 5: out.close(u32(0)); break;
          case 6: out.mdns((b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]) >>> 0, dv.getUint16(at + 4, true), b.subarray(6)); break;
        }
      }
    }

    // Calls fn with the byte arguments copied into the module (each becomes pointer, length), then drains.
    function call(fn, ...args) {
      const held = [];
      const flat = [];
      for (const a of args) {
        if (a instanceof Uint8Array) {
          const [p, n] = put(a);
          held.push([p, n]);
          flat.push(p, n);
        } else if (typeof a === "string") {
          const [p, n] = put(enc.encode(a));
          held.push([p, n]);
          flat.push(p, n);
        } else {
          flat.push(a);
        }
      }
      fn(...flat);
      for (const [p, n] of held) wasm.tz_free(p, n);
      drain();
    }

    return {
      start: (name, caps, secret, known) => call(wasm.tz_start, name, JSON.stringify(caps), secret, known),
      listening: (port, ip) => call(wasm.tz_listening, port, ip >>> 0),
      announceAgain: () => call(wasm.tz_announce_again),
      goodbye: () => call(wasm.tz_goodbye),
      accepted: (conn, from, udpPort) => call(wasm.tz_accepted, conn, from, udpPort),
      closed: (conn) => call(wasm.tz_closed, conn),
      control: (conn, bytes) => call(wasm.tz_control, conn, bytes, Date.now()),
      media: (conn, bytes) => call(wasm.tz_media, conn, bytes, Date.now()),
      mdns: (bytes, ip, port) => call(wasm.tz_mdns, bytes, ip >>> 0, port),
      tick: () => call(wasm.tz_tick, Date.now()),
      pairing: (open) => call(wasm.tz_pairing, open ? 1 : 0, Date.now()),
      key: (usage, down, mods) => call(wasm.tz_key, usage, down ? 1 : 0, mods, Date.now()),
      pointer: (x, y, buttons, wheel) => call(wasm.tz_pointer, x, y, buttons, wheel, Date.now()),
      latency: (slot, us) => call(wasm.tz_latency, slot, us, Date.now()),
      decoderFailed: (slot) => call(wasm.tz_decoder_failed, slot, Date.now()),
      rename: (name) => call(wasm.tz_rename, name),
      forgetAll: () => call(wasm.tz_forget_all),
      setTiles: (n) => call(wasm.tz_set_tiles, n),
      room: (on) => call(wasm.tz_room, on ? 1 : 0, Date.now()),
      focus: (slot) => call(wasm.tz_focus, slot),
      end: (slot) => call(wasm.tz_end, slot),
      timing: (slot) => call(wasm.tz_timing, slot, Date.now()),
      setTiming: (slot, laterMs, live) => call(wasm.tz_set_timing, slot, laterMs, live ? 1 : 0, Date.now()),
      pad: (p) => call(wasm.tz_pad, p.index, p.buttons, p.lt, p.rt, p.lx, p.ly, p.rx, p.ry, Date.now()),
    };
  }

  function b64decode(s) {
    if (typeof atob === "function") return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
    return new Uint8Array(Buffer.from(s, "base64"));
  }

  function dotted(ip) {
    return [ip >>> 24, (ip >>> 16) & 255, (ip >>> 8) & 255, ip & 255].join(".");
  }

  /** The screen: `parts` as above; `caps` the hello caps; `defaultName` until the screen is renamed. */
  function App(wasm, parts, caps, defaultName) {
    const { net, ui, player, sound, storage } = parts;
    let pin = null;
    let port = 0, ip = 0;
    let said = null; // [text, timer]
    let started = false;
    let room = false;
    let screenName = defaultName, screenId = "", fingerprint = "";
    // A network part that dials out (connect-out, the LG and VIDAA apps) tells each computer who this screen is.
    const tellIdentity = () => { if (net.identity && screenId) net.identity({ id: screenId, fp: fingerprint, name: screenName, pin: "remote" }); };
    // The computers showing, side by side in the order they started: { slot, index (its player), host }.
    let tiles = [];
    let focused = 0;
    // The focused computer's sound timing, as the core last said it; the keys held at the computer now.
    let timing = null;
    const down = new Set();
    // Each tile's delays from capture to picture, reported every 5 s.
    const delays = new Map();

    const core = Core(wasm, {
      send: (conn, b) => net.send(conn, b),
      media: (conn, b) => net.sendMedia(conn, b),
      close: (conn) => net.close(conn),
      mdns: (ip, port, b) => net.sendMdns(ip, port, b),
      event,
      frame: (slot, data, showAtMs, key, capturedMs) => {
        const t = tiles.find((x) => x.slot === slot);
        if (t) player.frame(t.index, data, key, showAtMs, capturedMs);
      },
      audio: (pcm, playAtMs) => sound.push(pcm, playAtMs),
    });

    function delay(index, us) {
      const t = tiles.find((x) => x.index === index);
      if (!t || us <= 0 || us > 5e6) return;
      const d = delays.get(t.slot) || { list: [], reported: 0 };
      delays.set(t.slot, d);
      d.list.push(us);
      if (d.list.length > 300) d.list.splice(0, 150);
      if (Date.now() - d.reported >= 5000 && d.list.length >= 10) {
        core.latency(t.slot, [...d.list].sort((a, b) => a - b)[d.list.length >> 1]);
        d.reported = Date.now();
      }
    }

    function say(text) {
      if (said) clearTimeout(said[1]);
      said = text ? [text, setTimeout(() => { said = null; ui.problem(null); }, SAID_MS)] : null;
      ui.problem(text);
    }

    function layout() {
      player.layout(tiles.map((t) => ({ index: t.index, focused: tiles.length > 1 && t.slot === focused })));
    }

    function freeIndex() {
      for (let i = 0; i < TILES; i++) if (!tiles.some((t) => t.index === i)) return i;
      return -1;
    }

    function known() {
      try { return JSON.parse(storage.get("screen.known") || "[]"); } catch (_) { return []; }
    }

    function event(e) {
      switch (e.t) {
        case "started_screen":
          storage.set("screen.secret", e.secret);
          screenId = e.id;
          fingerprint = e.fingerprint;
          tellIdentity();
          break;
        case "pin":
          pin = e.pin;
          ui.pin(pin);
          break;
        case "paired": {
          // A meeting room's guest isn't kept: it pairs again next time.
          if (!e.guest) {
            const before = known().find((x) => x[0] === e.id) || [];
            const k = known().filter((x) => x[0] !== e.id);
            k.push([e.id, e.key].concat(before.slice(2)));
            storage.set("screen.known", JSON.stringify(k));
          }
          say(null);
          break;
        }
        case "timing": {
          timing = e;
          // Kept with its computer, for its next cast (a meeting room's guest isn't kept).
          const k = known();
          const mine = k.find((x) => x[0] === e.host_id);
          if (mine && ((mine[2] || 0) !== e.later_ms || !!mine[3] !== e.live)) {
            mine[2] = e.later_ms;
            mine[3] = e.live;
            storage.set("screen.known", JSON.stringify(k));
          }
          break;
        }
        case "forget":
          storage.set("screen.known", JSON.stringify(known().filter((x) => x[0] !== e.id)));
          break;
        case "room":
          room = !!e.on;
          storage.set("screen.room", room ? "on" : "off");
          ui.room(room);
          break;
        case "started": {
          say(null);
          const codec = e.codec || "h264";
          let t = tiles.find((x) => x.slot === e.slot);
          if (!t) {
            let index = freeIndex();
            let ok = index >= 0 && player.start(index, codec, e.w, e.h);
            // The TV plays no more pictures at once: this many from now on; the one showing longest makes way.
            if (!ok && tiles.length) {
              const n = tiles.length;
              core.setTiles(n);
              storage.set("screen.streams", String(n));
              index = freeIndex();
              ok = index >= 0 && player.start(index, codec, e.w, e.h);
              if (ok) say(n === 1 ? "This TV shows one computer at a time, so " + e.host + " took over." : "This TV shows " + n + " computers at a time, so " + e.host + " took the place of the one that showed longest.");
            }
            if (!ok) {
              say("This TV couldn't play the picture from " + e.host + " (" + codec.toUpperCase() + ").");
              core.end(e.slot);
              return;
            }
            t = { slot: e.slot, index, host: e.host };
            tiles.push(t);
          } else if (!player.start(t.index, codec, e.w, e.h)) {
            say("This TV couldn't play the picture from " + e.host + " (" + codec.toUpperCase() + ").");
            core.end(e.slot);
            return;
          }
          focused = e.slot;
          ui.showing(true);
          if (ui.started) ui.started();
          layout();
          break;
        }
        case "stopped": {
          const t = tiles.find((x) => x.slot === e.slot);
          if (!t) break;
          tiles = tiles.filter((x) => x !== t);
          delays.delete(t.slot);
          player.stop(t.index);
          if (t.slot === focused && ui.closeHere) ui.closeHere();
          if (!tiles.length) {
            focused = 0;
            sound.stop();
            ui.showing(false);
            ui.wake();
          }
          layout();
          break;
        }
        case "focus":
          // The sound follows the focus: the old computer's queued sound goes.
          if (focused !== e.slot) sound.stop();
          focused = e.slot;
          layout();
          break;
        case "problem":
          say(e.text);
          break;
      }
    }

    const handlers = {
      listening(p, addr) {
        port = p;
        if (addr) ip = addr;
        core.listening(port, ip);
        ui.address(ip ? dotted(ip) + ":" + port : "");
        // Announced again after a second and after three (RFC 6762 8.3), so a computer that missed it hears it.
        setTimeout(() => core.announceAgain(), 1000);
        setTimeout(() => core.announceAgain(), 3000);
      },
      accepted: (conn, from, udpPort) => core.accepted(conn, from, udpPort),
      control: (conn, b) => core.control(conn, b),
      media: (conn, b) => core.media(conn, b),
      closed: (conn) => core.closed(conn),
      mdns: (b, from, fromPort) => core.mdns(b, from, fromPort),
      problem: (text) => say("Couldn't start listening for computers: " + text + "."),
    };

    const app = {
      /** Starts the receiver and the TV's sockets; `address` is the TV's own (a.b.c.d as a number), if known. */
      start(address) {
        if (started) return;
        started = true;
        if (address) ip = address >>> 0;
        const name = storage.get("screen.name") || defaultName;
        screenName = name;
        ui.name(name);
        const secret = storage.get("screen.secret");
        core.start(name, caps, secret ? b64decode(secret) : new Uint8Array(0), storage.get("screen.known") || "[]");
        // How many pictures this TV plays at once, learnt when it last refused a player (said in the hello).
        const streams = parseInt(storage.get("screen.streams") || "0", 10);
        if (streams > 0) core.setTiles(streams);
        net.start(handlers);
        if (storage.get("screen.room") === "on") core.room(true);
        setInterval(() => core.tick(), 1000);
      },
      showing: () => tiles.length > 0,
      /** How many computers show side by side now. */
      tiles: () => tiles.length,
      pin: () => pin,
      /** OK at rest: a PIN to pair with (a new one each time). */
      pair() {
        ui.wake();
        core.pairing(true);
      },
      key(usage, on, mods) {
        if (on) down.add(usage); else down.delete(usage);
        core.key(usage, on, mods || 0);
      },
      /** The keys held at the computer come up there (the panel over the picture opens: their own ups are its). */
      letGo() {
        for (const u of [...down]) app.key(u, false, 0);
      },
      /** The focused computer, for the panel over its picture: { host, later, inStep, grouped }, or null. */
      here() {
        const t = tiles.find((x) => x.slot === focused);
        timing = null;
        if (t) core.timing(t.slot);
        return t && timing ? { host: t.host, later: timing.later_ms, inStep: !timing.live, grouped: timing.grouped } : null;
      },
      /** What was chosen there: its sound this much later (ms), in step with other screens or not. */
      setHere(later, inStep) {
        if (focused) core.setTiming(focused, later, !inStep);
      },
      /** The remote's pointer, 0..65535 across the focused computer's picture (odp::input buttons, wheel in 1/120). */
      pointer: (x, y, buttons, wheel) => core.pointer(x, y, buttons, wheel || 0),
      /** The computer in picture `index` (the player's) gets the remote's keys, the sound and the controllers. */
      focusTile(index) {
        const t = tiles.find((x) => x.index === index);
        if (t) core.focus(t.slot);
      },
      /** A tile's delay from capture to picture (microseconds), reported to its computer every 5 s. */
      delay,
      decoderFailed(index) {
        const t = tiles.find((x) => x.index === index);
        if (t) core.decoderFailed(t.slot);
      },
      /** The next computer side by side gets the remote's keys, the sound and the controllers. */
      focusNext() {
        if (tiles.length < 2) return;
        const i = tiles.findIndex((t) => t.slot === focused);
        core.focus(tiles[(i + 1) % tiles.length].slot);
      },
      /** Ends the focused computer's showing (a meeting room's host sending a presenter away). */
      endFocused() {
        if (focused) core.end(focused);
      },
      /** A meeting room's screen (a PIN always showing, guests forgotten when they leave), or not. */
      setRoom: (on) => core.room(on),
      room: () => room,
      /** A game controller's whole state ({ index, buttons, lt, rt, lx, ly, rx, ry }), as often as it is polled. */
      pad: (p) => core.pad(p),
      rename(name) {
        name = (name || "").trim();
        if (!name) return;
        storage.set("screen.name", name);
        ui.name(name);
        core.rename(name);
        screenName = name;
        tellIdentity();
      },
      /** How many computers are paired here (kept, not a meeting room's guests). */
      paired: () => known().length,
      /** Forgets every computer paired here: each must be added again with a PIN. */
      forgetAll() {
        storage.set("screen.known", "[]");
        core.forgetAll();
      },
      /** The app is closing or going to the background. */
      goodbye: () => core.goodbye(),
      announce: () => core.announceAgain(),
    };
    return app;
  }

  /**
   * A W3C Gamepad (standard mapping) as an ODP controller state: buttons as odp::input::pad bits, triggers 0..255,
   * sticks -32768..32767 with up positive (as XInput).
   */
  function padOf(g, index) {
    const b = (i) => !!(g.buttons[i] && g.buttons[i].pressed);
    const bits = [[0, 1], [1, 2], [2, 4], [3, 8], [4, 16], [5, 32], [8, 64], [9, 128], [10, 256], [11, 512],
      [12, 1024], [13, 2048], [14, 4096], [15, 8192], [16, 16384]];
    let buttons = 0;
    for (const [i, bit] of bits) if (b(i)) buttons |= bit;
    const trig = (i) => Math.round(Math.max(0, Math.min(1, (g.buttons[i] && g.buttons[i].value) || 0)) * 255);
    const axis = (i, flip) => {
      const v = Math.max(-1, Math.min(1, g.axes[i] || 0)) * (flip ? -1 : 1);
      return Math.round(v * 32767);
    };
    return { index, buttons, lt: trig(6), rt: trig(7), lx: axis(0), ly: axis(1, true), rx: axis(2), ry: axis(3, true) };
  }

  const api = { Core, App, dotted, padOf };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.Screen = api;
})(typeof window !== "undefined" ? window : globalThis);
