// The screen's logic, between the receiver (core.wasm: odp's web receiver for each computer, Rust) and the TV (its
// sockets and player, its page). It knows nothing of Tizen: main.js gives it the TV's parts, and test/harness.js
// gives it Node's, so the same code is checked against odp-check on a computer.
//
// The parts it is given:
//   net:     start(handlers), send(conn, bytes), sendMedia(conn, bytes), close(conn), sendMdns(ip, port, bytes)
//            handlers: listening(port, ip), accepted(conn, from, udpPort), control(conn, bytes), media(conn, bytes),
//                      closed(conn), mdns(bytes, ip, port), problem(text)
//   ui:      name(text), pin(pin or null), address(text), problem(text or null), showing(on), wake()
//   player:  start(codec, w, h) -> true if it can play, frame(bytes, key, showAtMs, capturedMs) (times on this
//            TV's clock, 0 when not yet known: it shows each at its time), stop(); it reports its delay from capture
//            to picture through app.delay(us)
//   sound:   push(pcm, playAtMs), stop()
//   storage: get(key), set(key, value)
"use strict";

(function (root) {
  // How long something said on the resting screen stays (it also goes once a computer pairs or shows).
  const SAID_MS = 60000;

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
          case 3: out.frame(b.subarray(17), i64(0) / 1000, b[8] === 1, i64(9) / 1000); break;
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
      latency: (us) => call(wasm.tz_latency, us, Date.now()),
      decoderFailed: () => call(wasm.tz_decoder_failed, Date.now()),
      rename: (name) => call(wasm.tz_rename, name),
      forgetAll: () => call(wasm.tz_forget_all),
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
    let showing = false;
    let said = null; // [text, timer]
    let delays = [], reported = 0;
    let started = false;

    const core = Core(wasm, {
      send: (conn, b) => net.send(conn, b),
      media: (conn, b) => net.sendMedia(conn, b),
      close: (conn) => net.close(conn),
      mdns: (ip, port, b) => net.sendMdns(ip, port, b),
      event,
      frame: (data, showAtMs, key, capturedMs) => player.frame(data, key, showAtMs, capturedMs),
      audio: (pcm, playAtMs) => sound.push(pcm, playAtMs),
    });

    function delay(us) {
      if (us <= 0 || us > 5e6) return;
      delays.push(us);
      if (delays.length > 300) delays.splice(0, 150);
      if (Date.now() - reported >= 5000 && delays.length >= 10) {
        core.latency([...delays].sort((a, b) => a - b)[delays.length >> 1]);
        reported = Date.now();
      }
    }

    function say(text) {
      if (said) clearTimeout(said[1]);
      said = text ? [text, setTimeout(() => { said = null; ui.problem(null); }, SAID_MS)] : null;
      ui.problem(text);
    }

    function event(e) {
      switch (e.t) {
        case "started_screen":
          storage.set("screen.secret", e.secret);
          break;
        case "pin":
          pin = e.pin;
          ui.pin(pin);
          break;
        case "paired": {
          let known = [];
          try { known = JSON.parse(storage.get("screen.known") || "[]"); } catch (_) {}
          known = known.filter((k) => k[0] !== e.id);
          known.push([e.id, e.key]);
          storage.set("screen.known", JSON.stringify(known));
          say(null);
          break;
        }
        case "started":
          say(null);
          if (!player.start(e.codec || "h264", e.w, e.h)) {
            say("This TV couldn't play the picture from " + e.host + " (" + (e.codec || "h264").toUpperCase() + ").");
            return;
          }
          showing = true;
          ui.showing(true);
          break;
        case "stopped":
          showing = false;
          player.stop();
          sound.stop();
          ui.showing(false);
          ui.wake();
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
        ui.name(name);
        const secret = storage.get("screen.secret");
        core.start(name, caps, secret ? b64decode(secret) : new Uint8Array(0), storage.get("screen.known") || "[]");
        net.start(handlers);
        setInterval(() => core.tick(), 1000);
      },
      showing: () => showing,
      pin: () => pin,
      /** OK at rest: a PIN to pair with (a new one each time). */
      pair() {
        ui.wake();
        core.pairing(true);
      },
      key: (usage, down, mods) => core.key(usage, down, mods || 0),
      /** The player's delay from capture to picture (microseconds), reported to the computer every 5 s. */
      delay,
      decoderFailed: () => core.decoderFailed(),
      rename(name) {
        name = (name || "").trim();
        if (!name) return;
        storage.set("screen.name", name);
        ui.name(name);
        core.rename(name);
      },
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

  const api = { Core, App, dotted };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.Screen = api;
})(typeof window !== "undefined" ? window : globalThis);
