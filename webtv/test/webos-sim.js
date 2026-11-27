// The LG app in LG's webOS TV Simulator (one per webOS year), against odp-check --out on 127.0.0.1: the Simulator is
// started as LG's CLI starts it (<simulator> <app folder> <launch parameters>) with Chromium's DevTools port open; the
// app's PIN is read and a key pressed over the DevTools protocol, as in test/chromium.js.
//
// node test/webos-sim.js <Simulator.exe> <app folder> <odp-check> [--nopicture]
"use strict";
const { spawn } = require("child_process");
const fs = require("fs");
const path = require("path");

const [sim, appDir, odpCheck] = process.argv.slice(2);
const nopicture = process.argv.includes("--nopicture");
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  const odpPort = 54500 + Math.floor(Math.random() * 300);
  const debug = 9300 + Math.floor(Math.random() * 300);
  const params = { pair: true, computer: "127.0.0.1:" + odpPort };
  if (nopicture) params.nopicture = true;
  const browser = spawn(sim, [path.resolve(appDir), JSON.stringify(params), `--remote-debugging-port=${debug}`], { stdio: "ignore" });
  // The app's page among the Simulator's own (its frame, the inspector).
  let page = null, version = "";
  for (let i = 0; i < 300 && !page; i++) {
    await wait(200);
    try {
      const list = await (await fetch(`http://127.0.0.1:${debug}/json`)).json();
      version = (await (await fetch(`http://127.0.0.1:${debug}/json/version`)).json()).Browser;
      page = list.find((t) => /omninput-webos\/app\/index\.html|\/app\/index\.html/i.test(t.url) && t.webSocketDebuggerUrl);
    } catch (_) {}
  }
  if (!page) { console.log("FAIL the app's page didn't appear in " + path.basename(sim)); browser.kill(); process.exit(1); }
  const cdp = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r) => (cdp.onopen = r));
  let id = 0;
  const pending = new Map(), errors = [];
  cdp.onmessage = (m) => {
    const v = JSON.parse(m.data);
    if (v.id && pending.has(v.id)) { pending.get(v.id)(v.result); pending.delete(v.id); }
    if (v.method === "Runtime.exceptionThrown") errors.push(v.params.exceptionDetails.exception ? v.params.exceptionDetails.exception.description : v.params.exceptionDetails.text);
  };
  const send = (method, p = {}) => new Promise((r) => { const n = ++id; pending.set(n, r); cdp.send(JSON.stringify({ id: n, method, params: p })); });
  await send("Runtime.enable");
  const evaluate = async (e) => ((await send("Runtime.evaluate", { expression: e, returnByValue: true })) || {}).result?.value;
  const ua = await evaluate("navigator.userAgent");
  const h264 = await evaluate("!!(window.MediaSource && MediaSource.isTypeSupported('video/mp4; codecs=\"avc1.640033\"'))");
  let pin = "";
  for (let i = 0; i < 75 && !/^\d{3} \d{3}$/.test(pin); i++) { await wait(200); pin = (await evaluate("(document.getElementById('pin')||{}).textContent||''")) || ""; }
  console.log(path.basename(sim) + " | " + version + " | H.264 in Media Source: " + h264);
  console.log("  " + ua);
  if (!pin) { console.log("FAIL no PIN; errors: " + errors.join(" | ")); browser.kill(); process.exit(1); }
  const check = spawn(odpCheck, ["--out", pin.replace(" ", ""), "--port", String(odpPort), "--key", "25"]);
  let out = "";
  check.stdout.on("data", (d) => (out += d));
  check.stderr.on("data", (d) => (out += d));
  const keys = setInterval(async () => {
    for (const type of ["rawKeyDown", "keyUp"]) await send("Input.dispatchKeyEvent", { type, key: "ArrowRight", code: "ArrowRight", windowsVirtualKeyCode: 39, nativeVirtualKeyCode: 39 });
  }, 3000);
  const code = await new Promise((r) => check.on("close", r));
  clearInterval(keys);
  console.log(out.trim().split("\n").filter((l) => /^(pass|FAIL|skip)|odp\//.test(l)).map((l) => "  " + l).join("\n"));
  if (errors.length) console.log("page errors: " + errors.join(" | "));
  browser.kill();
  setTimeout(() => process.exit(code === 0 && !errors.length ? 0 : 1), 500);
})();
