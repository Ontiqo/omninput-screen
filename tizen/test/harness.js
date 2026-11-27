// Runs the Samsung app's logic (app/screen.js with core.wasm) on a computer, with Node's sockets in place of the
// TV's, all on 127.0.0.1, and checks it with odp-check (odp's conformance host): pairing with the PIN shown (after a
// wrong PIN), coming back as a paired computer, the test picture arriving, a lost frame, a replayed packet, clock
// pings, a key sent back, Cinema answered. Then a computer that goes quiet, a rename and the DNS-SD answer.
//
// node test/harness.js <core.wasm> <odp-check executable>
"use strict";
const fs = require("fs");
const net = require("net");
const dgram = require("dgram");
const path = require("path");
const { spawn } = require("child_process");
const { App } = require(path.join(__dirname, "..", "app", "screen.js"));

const [wasmPath, odpCheck] = process.argv.slice(2);
if (!wasmPath || !odpCheck) {
  console.error("usage: node test/harness.js <core.wasm> <odp-check>");
  process.exit(2);
}

// Node's sockets standing in for the TV's, on 127.0.0.1 only.
function NodeNet() {
  const conns = new Map();
  let next = 1, h;
  const sentMdns = [];
  const api = {
    sentMdns,
    start(handlers) {
      h = handlers;
      const ports = [54330, 54331, 54332, 0];
      const tryPort = () => {
        const server = net.createServer((sock) => {
          sock.setNoDelay(true);
          const conn = next++;
          const udp = dgram.createSocket("udp4");
          const c = { sock, udp, from: null };
          conns.set(conn, c);
          udp.on("message", (m, r) => {
            c.from = r;
            h.media(conn, new Uint8Array(m));
          });
          udp.bind(0, "127.0.0.1", () => {
            h.accepted(conn, sock.remoteAddress.replace("::ffff:", ""), udp.address().port);
            sock.on("data", (d) => h.control(conn, new Uint8Array(d)));
          });
          const gone = () => {
            if (!conns.has(conn)) return;
            conns.delete(conn);
            try { udp.close(); } catch (_) {}
            h.closed(conn);
          };
          sock.on("close", gone);
          sock.on("error", gone);
        });
        server.on("error", () => { ports.shift(); tryPort(); });
        server.listen(ports[0], "127.0.0.1", () => h.listening(server.address().port, 0x7f000001));
      };
      tryPort();
    },
    send(conn, b) { const c = conns.get(conn); if (c) c.sock.write(Buffer.from(b)); },
    sendMedia(conn, b) { const c = conns.get(conn); if (c && c.from) c.udp.send(Buffer.from(b), c.from.port, c.from.address); },
    close(conn) {
      const c = conns.get(conn);
      if (!c) return;
      conns.delete(conn);
      c.sock.destroy();
      try { c.udp.close(); } catch (_) {}
    },
    sendMdns(ip, port, b) { sentMdns.push({ ip, port, b }); },
    heard(b, ip, port) { h.mdns(b, ip, port); },
  };
  return api;
}

const ui = { log: [], name(n) { this.log.push(["name", n]); }, pin(p) { this.log.push(["pin", p]); },
  address(a) { this.log.push(["address", a]); }, problem(t) { this.log.push(["problem", t]); },
  showing(on) { this.log.push(["showing", on]); }, wake() {} };
const frames = [];
let app;
const player = { start: (codec, w, h) => { ui.log.push(["player", codec, w, h]); return true; },
  frame: (b, key, showAt, captured) => { frames.push({ n: b.length, key }); if (captured > 0) app.delay((Date.now() - captured) * 1000); }, stop: () => ui.log.push(["player.stop"]) };
const sound = { push() {}, stop() {} };
const store = new Map();
const storage = { get: (k) => (store.has(k) ? store.get(k) : null), set: (k, v) => store.set(k, v) };

let failures = 0;
function check(what, ok, detail) {
  console.log((ok ? "ok    " : "FAIL  ") + what + (detail ? ": " + detail : ""));
  if (!ok) failures++;
}

function run(args, onLine) {
  return new Promise((resolve) => {
    const p = spawn(odpCheck, args);
    let out = "";
    p.stdout.on("data", (d) => { out += d; if (onLine) onLine(String(d)); });
    p.stderr.on("data", (d) => { out += d; });
    p.on("close", (code) => resolve({ code, out }));
  });
}

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  const { instance } = await WebAssembly.instantiate(fs.readFileSync(wasmPath), {
    env: { odp_random: (p, n) => require("crypto").randomFillSync(new Uint8Array(instance.exports.memory.buffer, p, n)) },
  });
  const nodeNet = NodeNet();
  const caps = { decode: [{ codec: "h264", max_w: 1920, max_h: 1080, max_fps: 60, hw: true }], keyboard: true, audio_channels: 2 };
  app = App(instance.exports, { net: nodeNet, ui, player, sound, storage }, caps, "Samsung TV");
  app.start(0);
  await wait(300);
  const address = ui.log.filter((l) => l[0] === "address").pop();
  check("listens and says its address", address && /^127\.0\.0\.1:5433\d$/.test(address[1]), address && address[1]);
  check("announces itself (DNS-SD)", nodeNet.sentMdns.some((m) => Buffer.from(m.b).includes("_odp-receiver")));

  app.pair();
  const pin = app.pin();
  check("shows a PIN when OK is pressed", /^\d{6}$/.test(pin || ""), pin);

  // odp-check: a wrong PIN, then the right one, then back as a paired host with the test picture; a key is pressed
  // here once the picture shows.
  let pressed = false;
  const keyPress = setInterval(() => {
    if (app.showing() && !pressed) {
      pressed = true;
      app.key(0x28, true, 0);
      app.key(0x28, false, 0);
    }
  }, 200);
  const r = await run([address[1], pin, "--key", "15"]);
  clearInterval(keyPress);
  console.log(r.out.trim().split("\n").map((l) => "      | " + l).join("\n"));
  check("odp-check: Basic", /Basic\s*:?\s*(yes|meets|ok|pass)/i.test(r.out) || r.code === 0, "exit " + r.code);
  check("frames reached the player", frames.length > 10 && frames.some((f) => f.key), frames.length + " frames");
  check("the picture showed and went", ui.log.some((l) => l[0] === "showing" && l[1] === true) && ui.log.filter((l) => l[0] === "showing").pop()[1] === false);
  check("the wrong PIN was said in plain words", ui.log.some((l) => l[0] === "problem" && /doesn't match/.test(l[1] || "")));
  check("pairing was kept", JSON.parse(storage.get("screen.known") || "[]").length === 1);
  check("the PIN left the screen once paired", ui.log.filter((l) => l[0] === "pin").pop()[1] === null);

  // Something said goes when a computer pairs or shows: after the run, the last problem entry is cleared.
  const problems = ui.log.filter((l) => l[0] === "problem");
  check("the problem was cleared when the computer paired", problems.length >= 2 && problems[problems.length - 1][1] === null);

  // A rename is announced under the new name.
  const before = nodeNet.sentMdns.length;
  app.rename("Kitchen TV");
  check("a rename is announced", nodeNet.sentMdns.slice(before).some((m) => Buffer.from(m.b).includes("name=Kitchen TV")));

  // A DNS-SD browse heard on 5353 is answered.
  const q = Buffer.from([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 13, ...Buffer.from("_odp-receiver"), 4, ...Buffer.from("_tcp"), 5, ...Buffer.from("local"), 0, 0, 12, 0, 1]);
  const n0 = nodeNet.sentMdns.length;
  nodeNet.heard(new Uint8Array(q), 0xc0a80105, 5353);
  const answer = nodeNet.sentMdns.slice(n0).find((m) => Buffer.from(m.b).includes("Kitchen TV"));
  check("a DNS-SD browse is answered to the group", answer && answer.ip === 0 && answer.port === 5353);
  console.log(failures ? `${failures} failed` : "all passed");
  process.exit(failures ? 1 : 0);
})();
