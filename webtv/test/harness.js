// The LG / VIDAA app's logic in Node (screen.js and core.wasm, as on Samsung, with the connect-out network part,
// net.js, on Node's WebSocket), against odp-check in connect-out mode on 127.0.0.1: the TV dials the "computer",
// which pairs (after a wrong PIN), comes back paired, casts the test picture, gets a key back and checks the rest.
//
// node test/harness.js <core.wasm> <odp-check executable>
"use strict";
const fs = require("fs");
const path = require("path");
const { spawn } = require("child_process");
const { App } = require(path.join(__dirname, "..", "..", "tizen", "app", "screen.js"));
const { ConnectOut } = require(path.join(__dirname, "..", "app", "net.js"));

const [wasmPath, odpCheck] = process.argv.slice(2);
if (!wasmPath || !odpCheck || typeof WebSocket === "undefined") {
  console.error("usage: node test/harness.js <core.wasm> <odp-check>   (Node 22 or later: WebSocket)");
  process.exit(2);
}

const PORT = 54390 + Math.floor(Math.random() * 40);
const ui = { log: [], name(n) { this.log.push(["name", n]); }, pin(p) { this.log.push(["pin", p]); },
  address(a) { this.log.push(["address", a]); }, problem(t) { this.log.push(["problem", t]); },
  showing(on) { this.log.push(["showing", on]); }, wake() {}, room(on) { this.log.push(["room", on]); } };
const frames = [];
let app;
const player = { on: new Set(), layouts: [],
  start(i, codec, w, h) { this.on.add(i); return true; },
  frame(i, b, key, showAt, captured) { frames.push({ i, key }); if (captured > 0) app.delay(i, (Date.now() - captured) * 1000); },
  stop(i) { this.on.delete(i); },
  layout(list) { this.layouts.push(list); } };
const sound = { push() {}, stop() {} };
const store = new Map();
const storage = { get: (k) => (store.has(k) ? store.get(k) : null), set: (k, v) => store.set(k, v) };

let failures = 0;
function check(what, ok, detail) {
  console.log((ok ? "ok    " : "FAIL  ") + what + (detail ? ": " + detail : ""));
  if (!ok) failures++;
}
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  const { instance } = await WebAssembly.instantiate(fs.readFileSync(wasmPath), {
    env: { odp_random: (p, n) => require("crypto").randomFillSync(new Uint8Array(instance.exports.memory.buffer, p, n)) },
  });
  const net = ConnectOut({ addresses: ["127.0.0.1:" + PORT], scan: false });
  const caps = { decode: [{ codec: "h264", max_w: 1920, max_h: 1080, max_fps: 60, hw: true }], keyboard: true, audio_channels: 2 };
  app = App(instance.exports, { net, ui, player, sound, storage }, caps, "LG TV");
  app.start(0);
  app.pair();
  const pin = app.pin();
  check("shows a PIN", /^\d{6}$/.test(pin || ""), pin);

  // odp-check listens for the TV (connect-out); the TV, trying every 5 s, dials it.
  let pressed = false;
  const keyPress = setInterval(() => {
    if (app.showing() && !pressed) {
      pressed = true;
      app.key(0x28, true, 0);
      app.key(0x28, false, 0);
    }
  }, 200);
  const r = await new Promise((resolve) => {
    const p = spawn(odpCheck, ["--out", pin, "--port", String(PORT), "--key", "15"]);
    let out = "";
    p.stdout.on("data", (d) => (out += d));
    p.stderr.on("data", (d) => (out += d));
    p.on("close", (code) => resolve({ code, out }));
  });
  clearInterval(keyPress);
  console.log(r.out.trim().split("\n").map((l) => "      | " + l).join("\n"));
  check("the TV connected out to the computer", /connected out/.test(r.out));
  check("odp-check: Basic", r.code === 0, "exit " + r.code);
  check("odp-check: Synced, Interactive, Rooms", /Synced/.test(r.out.split("\n").pop() || r.out) && /pass\s+Interactive/.test(r.out) && /pass\s+Rooms/.test(r.out));
  check("frames reached the player", frames.length > 10 && frames.some((f) => f.key), frames.length + " frames");
  check("pairing was kept", JSON.parse(storage.get("screen.known") || "[]").length === 1);
  await wait(300);
  check("the picture went when the check ended", !app.showing());
  console.log(failures ? `${failures} failed` : "all passed");
  process.exit(failures ? 1 : 0);
})();
