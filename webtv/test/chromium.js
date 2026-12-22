// The LG / VIDAA page in a given Chromium (the version a TV year ships), headless, against odp-check --out: the page
// served from build/app on 127.0.0.1, its PIN read and a key pressed over the DevTools protocol. Chromium's own builds
// have no H.264, so ?nopicture takes the frames without showing them (the protocol path runs in full; Synced, which
// needs the picture decoded, can't pass there).
//
// node test/chromium.js <chrome.exe> <odp-check> [app folder]
"use strict";
const { spawn } = require("child_process");
const http = require("http");
const fs = require("fs");
const path = require("path");
const os = require("os");

const [chrome, odpCheck, dir = path.join(__dirname, "..", "build", "app")] = process.argv.slice(2);
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".wasm": "application/wasm", ".png": "image/png", ".json": "application/json" };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  // The page, on 127.0.0.1 only.
  const server = http.createServer((req, res) => {
    const f = path.join(dir, decodeURIComponent(req.url.split("?")[0]).replace(/^\/$/, "/index.html"));
    fs.readFile(f, (err, b) => {
      if (err) { res.writeHead(404); return res.end(); }
      res.writeHead(200, { "Content-Type": types[path.extname(f)] || "application/octet-stream" });
      res.end(b);
    });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const web = server.address().port;
  const odpPort = 54500 + Math.floor(Math.random() * 300);
  const debug = 9300 + Math.floor(Math.random() * 300);
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), "odp-chromium-"));
  const browser = spawn(chrome, ["--headless", "--mute-audio", "--disable-gpu", `--remote-debugging-port=${debug}`, `--user-data-dir=${profile}`,
    "--no-first-run", "--autoplay-policy=no-user-gesture-required", `http://127.0.0.1:${web}/?pair&nopicture&computer=127.0.0.1:${odpPort}`]);
  let version = "", page = null;
  for (let i = 0; i < 50 && !page; i++) {
    await wait(200);
    try {
      const list = await (await fetch(`http://127.0.0.1:${debug}/json`)).json();
      version = (await (await fetch(`http://127.0.0.1:${debug}/json/version`)).json()).Browser;
      page = list.find((t) => t.type === "page");
    } catch (_) {}
  }
  if (!page) { console.log("FAIL the browser didn't start"); process.exit(1); }
  const cdp = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r) => (cdp.onopen = r));
  let id = 0;
  const pending = new Map();
  const errors = [];
  cdp.onmessage = (m) => {
    const v = JSON.parse(m.data);
    if (v.id && pending.has(v.id)) { pending.get(v.id)(v.result); pending.delete(v.id); }
    if (v.method === "Runtime.exceptionThrown") errors.push(v.params.exceptionDetails.exception ? v.params.exceptionDetails.exception.description : v.params.exceptionDetails.text);
  };
  const send = (method, params = {}) => new Promise((r) => { const n = ++id; pending.set(n, r); cdp.send(JSON.stringify({ id: n, method, params })); });
  await send("Runtime.enable");
  const evaluate = async (expr) => ((await send("Runtime.evaluate", { expression: expr, returnByValue: true })) || {}).result?.value;
  let pin = "";
  for (let i = 0; i < 50 && !/^\d{3} \d{3}$/.test(pin); i++) { await wait(200); pin = (await evaluate("(document.getElementById('pin')||{}).textContent||''")) || ""; }
  console.log(version + ": PIN " + (pin || "none"));
  if (!pin) { console.log("errors: " + errors.join(" | ")); browser.kill(); process.exit(1); }
  const check = spawn(odpCheck, ["--out", pin.replace(" ", ""), "--port", String(odpPort), "--key", "25"]);
  let out = "";
  check.stdout.on("data", (d) => (out += d));
  check.stderr.on("data", (d) => (out += d));
  // The remote's Right, now and then, for the Interactive check.
  const keys = setInterval(async () => {
    for (const type of ["rawKeyDown", "keyUp"]) await send("Input.dispatchKeyEvent", { type, key: "ArrowRight", code: "ArrowRight", windowsVirtualKeyCode: 39, nativeVirtualKeyCode: 39 });
  }, 3000);
  const code = await new Promise((r) => check.on("close", r));
  clearInterval(keys);
  console.log(out.trim().split("\n").filter((l) => /^(pass|FAIL|skip)|odp\//.test(l)).map((l) => "  " + l).join("\n"));
  if (errors.length) console.log("page errors: " + errors.join(" | "));
  browser.kill();
  server.close();
  setTimeout(() => { try { fs.rmSync(profile, { recursive: true, force: true }); } catch (_) {} process.exit(code === 0 && !errors.length ? 0 : 1); }, 1000);
})();
