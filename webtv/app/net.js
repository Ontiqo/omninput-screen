// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Connect-out (odp SPEC 1.4): the network part for TVs whose apps can only make outgoing connections (LG webOS,
// Hisense VIDAA, Titan OS, VIZIO OS). It finds the computers running Omninput (by trying this TV's network on their
// port, and any address typed in the settings), keeps a lobby WebSocket open to each, and opens a dial WebSocket for
// each connection a computer asks for. To screen.js each dial is a connection like any other: control bytes and media
// datagrams.
//
// Where the TV doesn't say its own address (VIDAA, Titan OS, VIZIO OS), the networks homes use most are tried: the
// router's address on each (.1, .254) is knocked on, and the networks that answer are looked through first.
//
// ConnectOut({ ip, port, addresses, scan, guess }) -> net for screen.js, plus identity({id, fp, name, pin}),
// hosts() -> [{ address, name }], and add(address). ConnectOut.localAddress() -> this TV's IPv4 address from
// WebRTC (as a number), or 0 where the browser hides it.
"use strict";

(function (root) {
  const PORT = 54334;
  // The /24 networks home and office routers hand out most (their makers' defaults), in about that order.
  const LIKELY = ["192.168.1", "192.168.0", "192.168.178", "192.168.68", "192.168.86", "192.168.2", "192.168.50",
    "192.168.31", "192.168.8", "192.168.10", "192.168.100", "192.168.88", "192.168.15", "192.168.20", "10.0.0",
    "10.0.1", "10.1.1", "10.0.0", "172.16.0"].filter((s, i, a) => a.indexOf(s) === i);
  // A router on this TV's own network answers (refuses the port) in milliseconds; elsewhere the knock goes unanswered.
  const KNOCK_MS = 2500;

  function ConnectOut(opts) {
    const port = (opts && opts.port) || PORT;
    const WS = (opts && opts.WebSocket) || root.WebSocket;
    let h = null, me = null, next = 1;
    const lobbies = new Map(); // "a.b.c.d:port" -> { ws, name, open }
    const dials = new Map(); // conn -> ws
    const wanted = new Set(((opts && opts.addresses) || []).map(norm));

    function norm(a) {
      a = String(a).trim();
      return /:\d+$/.test(a) ? a : a + ":" + port;
    }

    function text(ws, v) {
      if (ws.readyState === 1) ws.send(JSON.stringify(v));
    }

    function bytes(ws, channel, b) {
      if (ws.readyState !== 1) return;
      const m = new Uint8Array(b.length + 1);
      m[0] = channel;
      m.set(b, 1);
      ws.send(m);
    }

    /** A lobby to the computer at `addr`: kept open, opened again after it closes (while it is wanted). */
    function lobby(addr, probe) {
      if (lobbies.has(addr)) return;
      let ws;
      try { ws = new WS("ws://" + addr + "/odp-out"); } catch (_) { return; }
      const l = { ws, name: "", open: false };
      lobbies.set(addr, l);
      ws.onopen = () => {
        l.open = true;
        wanted.add(addr);
        if (me) text(ws, Object.assign({ t: "screen" }, me));
      };
      ws.onmessage = (m) => {
        if (typeof m.data !== "string") return;
        let v;
        try { v = JSON.parse(m.data); } catch (_) { return; }
        if (v.t === "host") l.name = v.name || "";
        else if (v.t === "dial") dial(addr, v.n);
      };
      ws.onclose = ws.onerror = () => {
        if (lobbies.get(addr) !== l) return;
        lobbies.delete(addr);
        // A computer that was there: try it again in a little while (it restarted, or the network blinked).
        if (wanted.has(addr) && (l.open || !probe)) setTimeout(() => lobby(addr, false), 5000);
      };
    }

    /** A connection the computer asked for: a WebSocket of its own, one receiver in screen.js. */
    function dial(addr, n) {
      let ws;
      try { ws = new WS("ws://" + addr + "/odp-out/dial/" + n); } catch (_) { return; }
      ws.binaryType = "arraybuffer";
      const conn = next++;
      let accepted = false;
      ws.onmessage = (m) => {
        if (typeof m.data === "string") {
          let v;
          try { v = JSON.parse(m.data); } catch (_) { return; }
          if (v.udp_port && !accepted) {
            accepted = true;
            dials.set(conn, ws);
            h.accepted(conn, addr.replace(/:\d+$/, ""), v.udp_port);
          }
          return;
        }
        const b = new Uint8Array(m.data);
        if (!accepted || b.length === 0) return;
        if (b[0] === 0) h.control(conn, b.subarray(1));
        else if (b[0] === 1) h.media(conn, b.subarray(1));
      };
      ws.onclose = () => {
        if (dials.get(conn) === ws) {
          dials.delete(conn);
          h.closed(conn);
        }
      };
    }

    /** Every address on these /24 networks ("a.b.c"), a few at a time: the ones answering are computers running
     *  Omninput. `own` is this TV's address on the first, skipped. */
    function sweep(bases, own) {
      const all = [];
      for (const base of bases) for (let i = 1; i < 255; i++) if (!(base === bases[0] && i === own)) all.push(base + "." + i + ":" + port);
      let at = 0;
      const batch = () => {
        for (const a of all.slice(at, at + 32)) if (!lobbies.has(a) && !wanted.has(a)) lobby(a, true);
        at += 32;
        if (at < all.length) setTimeout(batch, 1500);
      };
      batch();
    }

    /** How long `addr` takes to answer on the port (refused or open), or Infinity when it doesn't within KNOCK_MS. */
    function knock(addr) {
      return new Promise((resolve) => {
        const t0 = Date.now();
        let ws = null, done = false;
        const end = (ms) => {
          if (done) return;
          done = true;
          clearTimeout(timer);
          if (ws) { ws.onopen = ws.onerror = ws.onclose = null; try { ws.close(); } catch (_) {} }
          resolve(ms);
        };
        const timer = setTimeout(() => end(Infinity), KNOCK_MS);
        try { ws = new WS("ws://" + addr + "/odp-out"); } catch (_) { return end(Infinity); }
        ws.onopen = ws.onerror = ws.onclose = () => end(Date.now() - t0);
      });
    }

    /** The likely networks whose router answered, quickest first (none answering: the two commonest). */
    async function guess() {
      const nets = (opts && opts.likely) || LIKELY;
      const times = await Promise.all(nets.map((n) => Promise.all([knock(n + ".1:" + port), knock(n + ".254:" + port)]).then((t) => Math.min(...t))));
      const found = nets.map((n, i) => [n, times[i]]).filter(([, t]) => t < Infinity).sort((a, b) => a[1] - b[1]).map(([n]) => n);
      return found.length ? found : nets.slice(0, 2);
    }

    function scan() {
      const ip = opts && opts.ip;
      if (ip) sweep([[ip >>> 24, (ip >>> 16) & 255, (ip >>> 8) & 255].join(".")], ip & 255);
      else if (opts && opts.guess) guess().then((bases) => sweep(bases, 0));
    }

    return {
      start(handlers) {
        h = handlers;
        // No listening here: the computers are dialled; there's no address of this TV for them to type.
        h.listening(0, 0);
        for (const a of wanted) lobby(a, false);
        if (!opts || opts.scan !== false) {
          scan();
          // Computers that start later: another look every two minutes.
          setInterval(scan, 120000);
        }
      },
      /** Who this screen is (sent to each computer first, and again after a rename). */
      identity(v) {
        me = v;
        for (const l of lobbies.values()) if (l.open) text(l.ws, Object.assign({ t: "screen" }, me));
      },
      send(conn, b) { const ws = dials.get(conn); if (ws) bytes(ws, 0, b); },
      sendMedia(conn, b) { const ws = dials.get(conn); if (ws) bytes(ws, 1, b); },
      close(conn) {
        const ws = dials.get(conn);
        if (!ws) return;
        dials.delete(conn);
        try { ws.close(); } catch (_) {}
      },
      // DNS-SD is the computers' to do here (_odp-host._tcp); this TV announces nothing.
      sendMdns() {},
      /** The computers connected now. */
      hosts: () => [...lobbies.entries()].filter(([, l]) => l.open).map(([address, l]) => ({ address, name: l.name })),
      /** A computer by its address (typed in the settings): dialled now and kept. */
      add(address) {
        const a = norm(address);
        wanted.add(a);
        lobby(a, false);
        return a;
      },
    };
  }

  /** This TV's IPv4 address from a WebRTC host candidate, or 0 (browsers since 2019 hide it behind a .local name). */
  function localAddress(PC) {
    PC = PC || root.RTCPeerConnection || root.webkitRTCPeerConnection;
    if (!PC) return Promise.resolve(0);
    return new Promise((resolve) => {
      let pc = null, done = false;
      const end = (v) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        try { pc.close(); } catch (_) {}
        resolve(v);
      };
      const timer = setTimeout(() => end(0), 1500);
      try {
        pc = new PC({ iceServers: [] });
        pc.createDataChannel("a");
        pc.onicecandidate = (e) => {
          const m = e.candidate && /(?:^|\s)(\d+)\.(\d+)\.(\d+)\.(\d+)\s\d+\styp\shost/.exec(e.candidate.candidate);
          if (m && m[1] !== "127" && !(m[1] === "169" && m[2] === "254")) end(((+m[1] << 24) | (+m[2] << 16) | (+m[3] << 8) | +m[4]) >>> 0);
          else if (!e.candidate) end(0);
        };
        pc.createOffer().then((o) => pc.setLocalDescription(o)).catch(() => end(0));
      } catch (_) {
        end(0);
      }
    });
  }

  const api = { ConnectOut, PORT, LIKELY, localAddress };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.ConnectOut = api;
})(typeof window !== "undefined" ? window : globalThis);
