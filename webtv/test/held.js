// OK held on the remote at rest opens the settings at the meeting room's line and changes nothing by itself; let go, it
// chooses nothing; pressed again, it chooses. The page as built, in a headless Chromium on 127.0.0.1.
//
// node test/held.js <chrome.exe> [app folder]
"use strict";
const { spawn } = require("child_process");
const http = require("http");
const fs = require("fs");
const path = require("path");
const os = require("os");

const [chrome, dir = path.join(__dirname, "..", "build", "app")] = process.argv.slice(2);
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".wasm": "application/wasm", ".png": "image/png", ".json": "application/json" };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  const server = http.createServer((req, res) => {
    const f = path.join(dir, decodeURIComponent(req.url.split("?")[0]).replace(/^\/$/, "/index.html"));
    fs.readFile(f, (err, b) => {
      res.writeHead(err ? 404 : 200, { "Content-Type": types[path.extname(f)] || "application/octet-stream" });
      res.end(b);
    });
  });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  const debug = 9300 + Math.floor(Math.random() * 300);
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), "odp-held-"));
  const browser = spawn(chrome, ["--headless", "--disable-gpu", `--remote-debugging-port=${debug}`, `--user-data-dir=${profile}`, "--no-first-run",
    `http://127.0.0.1:${server.address().port}/?computer=127.0.0.1:9`]);
  let page = null;
  for (let i = 0; i < 50 && !page; i++) {
    await wait(200);
    try { page = (await (await fetch(`http://127.0.0.1:${debug}/json`)).json()).find((t) => t.type === "page"); } catch (_) {}
  }
  if (!page) { console.log("FAIL the browser didn't start"); process.exit(1); }
  const cdp = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r) => (cdp.onopen = r));
  let id = 0;
  const pending = new Map();
  cdp.onmessage = (m) => { const v = JSON.parse(m.data); if (pending.has(v.id)) { pending.get(v.id)(v.result); pending.delete(v.id); } };
  const send = (method, params = {}) => new Promise((r) => { const n = ++id; pending.set(n, r); cdp.send(JSON.stringify({ id: n, method, params })); });
  const evaluate = async (expression) => ((await send("Runtime.evaluate", { expression, returnByValue: true })) || {}).result?.value;
  const ok = (type, autoRepeat) => send("Input.dispatchKeyEvent", { type, autoRepeat, key: "Enter", code: "Enter", windowsVirtualKeyCode: 13, nativeVirtualKeyCode: 13 });
  const now = () => evaluate(`({ open: document.getElementById("settings").classList.contains("open"),
    line: (document.querySelector("#menu .item.focus") || { getAttribute() {} }).getAttribute("data-do"),
    room: localStorage.getItem("screen.room"), words: (document.querySelector('[data-do="room"]') || {}).textContent })`);
  let failed = 0;
  const check = (what, pass, saw) => { console.log((pass ? "pass " : "FAIL ") + what + (pass ? "" : ": " + JSON.stringify(saw))); failed += !pass; };
  await wait(1500);
  const before = await now();
  await ok("rawKeyDown");
  for (let i = 0; i < 12; i++) { await wait(100); await ok("rawKeyDown", true); }
  let s = await now();
  check("held, the settings open at the meeting room's line", s.open && s.line === "room", s);
  check("nothing changed by holding", s.words === before.words, s);
  await ok("keyUp");
  await wait(100);
  s = await now();
  check("let go, it stays there", s.open && s.words === before.words, s);
  await ok("rawKeyDown");
  await ok("keyUp");
  await wait(200);
  s = await now();
  check("pressed, it chooses", !s.open && s.words !== before.words, s);
  browser.kill();
  server.close();
  await wait(300);
  try { fs.rmSync(profile, { recursive: true, force: true }); } catch (_) {}
  process.exit(failed ? 1 : 0);
})();
