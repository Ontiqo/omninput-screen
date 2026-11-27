// Connect-out (odp SPEC 1.4): the network part for TVs whose apps can only make outgoing connections (LG webOS,
// Hisense VIDAA). It finds the computers running Omninput (by trying this TV's network on their port, and any address
// typed in the settings), keeps a lobby WebSocket open to each, and opens a dial WebSocket for each connection a
// computer asks for. To screen.js each dial is a connection like any other: control bytes and media datagrams.
//
// ConnectOut({ ip, port, addresses, scan }) -> net for screen.js, plus identity({id, fp, name, pin}),
// hosts() -> [{ address, name }], and add(address).
"use strict";

(function (root) {
  const PORT = 54334;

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

    /** Every address on this TV's /24, a few at a time: the ones answering are computers running Omninput. */
    function scan() {
      const ip = opts && opts.ip;
      if (!ip) return;
      const base = [ip >>> 24, (ip >>> 16) & 255, (ip >>> 8) & 255].join(".");
      const own = ip & 255;
      const all = [];
      for (let i = 1; i < 255; i++) if (i !== own) all.push(base + "." + i + ":" + port);
      let at = 0;
      const batch = () => {
        for (const a of all.slice(at, at + 32)) if (!lobbies.has(a) && !wanted.has(a)) lobby(a, true);
        at += 32;
        if (at < all.length) setTimeout(batch, 1500);
      };
      batch();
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

  const api = { ConnectOut, PORT };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.ConnectOut = api;
})(typeof window !== "undefined" ? window : globalThis);
