// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// net.js finding computers where the TV doesn't say its own address (VIDAA, Titan OS, VIZIO OS), with a stand-in
// WebSocket for a made-up home network: the router answers on 192.168.178.1 (a Fritz!Box's), a computer runs Omninput
// on 192.168.178.20, nothing else answers. The likely networks' routers are knocked on, the one that answers is looked
// through, and the computer's lobby opens; with no answer at all, the two commonest networks are looked through.
// Also: the TV's address from a WebRTC host candidate, and none from a .local (hidden) one.
//
// node test/net.js
"use strict";
const path = require("path");
const { ConnectOut, localAddress, LIKELY } = require(path.join(__dirname, "..", "app", "net.js"));

let failures = 0;
function check(what, ok, detail) {
  console.log((ok ? "ok    " : "FAIL  ") + what + (detail ? ": " + detail : ""));
  if (!ok) failures++;
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

/** A WebSocket on a made-up network: `answers` maps "a.b.c.d" to "open" (Omninput) or "refused" (no Omninput). */
function network(answers) {
  const tried = [];
  class WS {
    constructor(url) {
      this.url = url;
      this.readyState = 0;
      const host = /^ws:\/\/([\d.]+):/.exec(url)[1];
      tried.push(url);
      const a = answers[host];
      if (a === "open") setTimeout(() => { this.readyState = 1; this.onopen && this.onopen(); }, 5);
      else if (a === "refused") setTimeout(() => { this.readyState = 3; this.onerror && this.onerror(); this.onclose && this.onclose(); }, 5);
      // Otherwise: no answer (the knock times out, a lobby stays pending).
    }
    send() {}
    close() { this.readyState = 3; }
  }
  return { WS, tried };
}

(async () => {
  // A Fritz!Box network.
  {
    const { WS, tried } = network({ "192.168.178.1": "refused", "192.168.178.20": "open" });
    const net = ConnectOut({ WebSocket: WS, guess: true });
    net.start({ listening() {}, accepted() {}, control() {}, media() {}, closed() {} });
    for (let i = 0; i < 60 && !net.hosts().length; i++) await wait(100);
    const hosts = net.hosts().map((h) => h.address);
    check("the computer on 192.168.178.20 found", hosts.includes("192.168.178.20:54334"), JSON.stringify(hosts));
    check("every likely network's router knocked on", LIKELY.every((n) => tried.includes("ws://" + n + ".1:54334/odp-out")), LIKELY.length + " networks");
    const swept = new Set(tried.filter((u) => !/\.(1|254):/.test(u)).map((u) => u.replace(/^ws:\/\/([\d]+\.[\d]+\.[\d]+)\..*$/, "$1")));
    check("only the answering network looked through", swept.size === 1 && swept.has("192.168.178"), [...swept].join(" "));
  }
  // Nothing answers: the two commonest networks.
  {
    const { WS, tried } = network({});
    const net = ConnectOut({ WebSocket: WS, guess: true, likely: ["192.168.1", "192.168.0", "10.0.0"] });
    net.start({ listening() {}, accepted() {}, control() {}, media() {}, closed() {} });
    await wait(4000);
    const swept = new Set(tried.filter((u) => !/\.(1|254):/.test(u)).map((u) => u.replace(/^ws:\/\/([\d]+\.[\d]+\.[\d]+)\..*$/, "$1")));
    check("no router answering: 192.168.1 and 192.168.0 looked through", swept.has("192.168.1") && !swept.has("10.0.0"), [...swept].join(" "));
  }
  // The TV says its address: that network only, no knocking.
  {
    const { WS, tried } = network({ "10.0.1.7": "open" });
    const net = ConnectOut({ WebSocket: WS, ip: ((10 << 24) | (0 << 16) | (1 << 8) | 33) >>> 0 });
    net.start({ listening() {}, accepted() {}, control() {}, media() {}, closed() {} });
    for (let i = 0; i < 30 && !net.hosts().length; i++) await wait(100);
    check("with the TV's address: its network looked through, nothing knocked", net.hosts().length === 1 && !tried.some((u) => u.startsWith("ws://192.168.")),
      net.hosts().map((h) => h.address).join());
  }
  // WebRTC.
  const pc = (cand) => class {
    createDataChannel() {}
    createOffer() { return Promise.resolve({}); }
    setLocalDescription() {
      setTimeout(() => { this.onicecandidate({ candidate: { candidate: cand } }); this.onicecandidate({ candidate: null }); }, 5);
      return Promise.resolve();
    }
    close() {}
  };
  const a = await localAddress(pc("candidate:1 1 udp 2122260223 192.168.1.42 54400 typ host generation 0"));
  check("the TV's address from a WebRTC host candidate", a === ((192 << 24) | (168 << 16) | (1 << 8) | 42) >>> 0, String(a));
  const b = await localAddress(pc("candidate:1 1 udp 2122260223 4f1c8a3e-0b7a-4a39-9d0e-1c2b3a4d5e6f.local 54400 typ host generation 0"));
  check("a hidden (.local) candidate gives no address", b === 0);
  console.log(failures ? `${failures} failed` : "all passed");
  process.exit(failures ? 1 : 0);
})();
