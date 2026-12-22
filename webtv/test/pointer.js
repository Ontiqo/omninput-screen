// The Magic Remote's pointer in the LG page (build/app), in a given Chromium with LG's user agent, headless: the
// settings' lines take the pointer and its clicks, a click at rest asks for a PIN, and while a computer shows (odp-check
// --out --show) moves, presses and the wheel reach it as odp input (odp-check prints each "input Pointer").
//
// node test/pointer.js <chrome.exe> <odp-check> [app folder]
"use strict";
const { spawn } = require("child_process");
const http = require("http");
const fs = require("fs");
const path = require("path");
const os = require("os");

const [chrome, odpCheck, dir = path.join(__dirname, "..", "build", "app")] = process.argv.slice(2);
const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".wasm": "application/wasm", ".png": "image/png", ".json": "application/json" };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const UA = "Mozilla/5.0 (Web0S; Linux/SmartTV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/108.0.0.0 Safari/537.36 WebAppManager";

(async () => {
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
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), "odp-pointer-"));
  const browser = spawn(chrome, ["--headless", "--mute-audio", "--disable-gpu", `--remote-debugging-port=${debug}`, `--user-data-dir=${profile}`,
    "--no-first-run", "--window-size=1920,1080", `--user-agent=${UA}`, `http://127.0.0.1:${web}/?nopicture&computer=127.0.0.1:${odpPort}`]);
  let page = null;
  for (let i = 0; i < 50 && !page; i++) {
    await wait(200);
    try { page = (await (await fetch(`http://127.0.0.1:${debug}/json`)).json()).find((t) => t.type === "page"); } catch (_) {}
  }
  if (!page) { console.log("FAIL the browser didn't start"); process.exit(1); }
  const cdp = new WebSocket(page.webSocketDebuggerUrl);
  await new Promise((r) => (cdp.onopen = r));
  let id = 0;
  const pending = new Map(), errors = [];
  cdp.onmessage = (m) => {
    const v = JSON.parse(m.data);
    if (v.id && pending.has(v.id)) { pending.get(v.id)(v.result); pending.delete(v.id); }
    if (v.method === "Runtime.exceptionThrown") errors.push(v.params.exceptionDetails.exception ? v.params.exceptionDetails.exception.description : v.params.exceptionDetails.text);
  };
  const send = (method, params = {}) => new Promise((r) => { const n = ++id; pending.set(n, r); cdp.send(JSON.stringify({ id: n, method, params })); });
  await send("Runtime.enable");
  const evaluate = async (expr) => ((await send("Runtime.evaluate", { expression: expr, returnByValue: true })) || {}).result?.value;
  const key = async (code, k) => { for (const type of ["rawKeyDown", "keyUp"]) await send("Input.dispatchKeyEvent", { type, key: k, code: k, windowsVirtualKeyCode: code, nativeVirtualKeyCode: code }); };
  const mouse = (type, x, y, extra = {}) => send("Input.dispatchMouseEvent", Object.assign({ type, x, y, button: "none" }, extra));
  const click = async (x, y) => {
    await mouse("mouseMoved", x, y);
    await mouse("mousePressed", x, y, { button: "left", buttons: 1, clickCount: 1 });
    await mouse("mouseReleased", x, y, { button: "left", buttons: 0, clickCount: 1 });
  };
  const centre = async (sel) => evaluate(`(() => { const r = document.querySelector(${JSON.stringify(sel)}).getBoundingClientRect(); return [r.left + r.width / 2, r.top + r.height / 2]; })()`);
  let failed = 0;
  const ok = (good, what) => { console.log((good ? "pass " : "FAIL ") + what); if (!good) failed++; };

  for (let i = 0; i < 50 && !(await evaluate("document.getElementById('name') && document.getElementById('name').textContent")); i++) await wait(200);
  ok(await evaluate("TvPlatform.pointer === true"), "LG's user agent: the page takes the pointer");

  // The settings: Down opens them; the pointer over a line focuses it; a click on Close closes them.
  await key(40, "ArrowDown");
  await wait(300);
  ok(await evaluate("document.getElementById('settings').classList.contains('open')"), "Down opens the settings");
  const [ax, ay] = await centre('#menu .item[data-do="about"]');
  await mouse("mouseMoved", ax, ay);
  await wait(100);
  ok(await evaluate("document.querySelector('#menu .item[data-do=\"about\"]').classList.contains('focus')"), "the pointer over a line focuses it");
  await mouse("mouseWheel", ax, ay, { deltaX: 0, deltaY: 120 });
  await wait(100);
  ok(await evaluate("document.querySelector('#menu .item[data-do=\"close\"]').classList.contains('focus')"), "the wheel moves down a line");
  await click(ax, ay);
  await wait(200);
  ok(await evaluate("document.getElementById('about').style.display !== 'none'"), "a click on About opens it");
  const [bx, by] = await centre('#about .item[data-do="back"]');
  await click(bx, by);
  await wait(200);
  const [cx, cy] = await centre('#menu .item[data-do="close"]');
  await click(cx, cy);
  await wait(200);
  ok(await evaluate("!document.getElementById('settings').classList.contains('open')"), "Back, then Close, by clicks");

  // At rest a click asks for a PIN; a click on the footer opens the settings.
  await click(400, 300);
  let pin = "";
  for (let i = 0; i < 25 && !/^\d{3} \d{3}$/.test(pin); i++) { await wait(200); pin = (await evaluate("(document.getElementById('pin')||{}).textContent||''")) || ""; }
  ok(/^\d{3} \d{3}$/.test(pin), "a click at rest shows a PIN");
  const [fx, fy] = await centre("#footer");
  await click(fx, fy);
  await wait(200);
  ok(await evaluate("document.getElementById('settings').classList.contains('open')"), "a click on the footer opens the settings");
  await key(27, "Escape");
  await wait(200);

  // A computer shows: the pointer goes to it.
  const check = spawn(odpCheck, ["--out", pin.replace(" ", ""), "--port", String(odpPort), "--show", "60", "--target", "200", "--name", "Laptop"]);
  let out = "";
  check.stdout.on("data", (d) => (out += d));
  check.stderr.on("data", (d) => (out += d));
  for (let i = 0; i < 60 && !(await evaluate("document.body.classList.contains('showing')")); i++) await wait(200);
  ok(await evaluate("document.body.classList.contains('showing')"), "the computer shows");
  await wait(500);
  const [mx, my] = await centre("#picture");
  await mouse("mouseMoved", mx, my);
  await wait(100);
  await mouse("mousePressed", mx, my, { button: "left", buttons: 1, clickCount: 1 });
  await wait(100);
  await mouse("mouseReleased", mx, my, { button: "left", buttons: 0, clickCount: 1 });
  await wait(100);
  await mouse("mouseWheel", mx, my, { deltaX: 0, deltaY: -120 });
  await wait(1500);

  // This screen's panel over the picture: Back held, then the arrows, OK, the pointer.
  const hold = async (code, k, ms) => { await send("Input.dispatchKeyEvent", { type: "rawKeyDown", key: k, windowsVirtualKeyCode: code, nativeVirtualKeyCode: code }); await wait(ms); await send("Input.dispatchKeyEvent", { type: "keyUp", key: k, windowsVirtualKeyCode: code, nativeVirtualKeyCode: code }); await wait(150); };
  const lines = () => evaluate("Array.from(document.querySelectorAll('#over .item')).map((e) => (e.classList.contains('focus') ? '>' : '') + e.textContent.replace(/[^ -~]/g, '').trim()).join(' | ')");
  const open = () => evaluate("document.getElementById('over').classList.contains('open')");
  await hold(461, "GoBack", 100);
  ok(!(await open()), "a press of Back goes to the computer");
  await hold(461, "GoBack", 1000);
  ok(await open(), "Back held opens this screen's panel");
  ok((await lines()) === ">Sound timing: normal | In step with other screens: on | Stop showing Laptop | Close", "its lines: " + (await lines()));
  const shot = async (name) => { if (process.env.SHOTS) fs.writeFileSync(path.join(process.env.SHOTS, name + ".png"), Buffer.from((await send("Page.captureScreenshot")).data, "base64")); };
  await shot("panel");
  for (let i = 0; i < 4; i++) await key(39, "ArrowRight");
  await key(37, "ArrowLeft");
  ok(/^>Sound timing: 15 ms later/.test(await lines()), "Right and Left move the sound: " + (await lines()));
  ok(await evaluate("JSON.parse(localStorage.getItem('screen.known'))[0][2] === 15"), "it is kept with its computer");
  await key(40, "ArrowDown");
  await key(13, "Enter");
  ok(/>In step with other screens: off/.test(await lines()), "OK takes it out of step");
  const nth = (n) => evaluate(`(() => { const r = document.querySelectorAll("#over .item")[${n}].getBoundingClientRect(); return [r.left, r.width, r.top + r.height / 2]; })()`);
  const [lx, lw, ly] = await nth(0);
  await click(lx + lw * 0.9, ly);
  ok(/^>Sound timing: 20 ms later/.test(await lines()), "a click on the line's right half moves it later: " + (await lines()));
  await click(lx + lw / 2, 900);
  ok(!(await open()), "a click outside closes it");
  // Held at the middle of the top edge.
  await mouse("mousePressed", 960, 20, { button: "left", buttons: 1, clickCount: 1 });
  await wait(1000);
  await mouse("mouseReleased", 960, 20, { button: "left", buttons: 0, clickCount: 1 });
  await wait(200);
  ok(await open(), "a press held at the top opens it");
  await key(13, "Enter");
  ok(/^>Sound timing: normal/.test(await lines()), "OK puts the sound back");
  await key(38, "ArrowUp");
  await key(38, "ArrowUp");
  await key(13, "Enter");
  await wait(500);
  ok(await evaluate("!document.body.classList.contains('showing')"), "Stop showing: the resting screen is back");
  ok(await evaluate("document.getElementById('pin').textContent === ''"), "and no PIN opened");
  await wait(500);
  ok(/sound moved 15 ms/.test(out) && /sound moved 0 ms/.test(out) && /the screen ended it/.test(out), "the computer heard of each: " + (out.match(/^(sound moved|the screen ended).*/gm) || []).join(", "));
  ok((out.match(/^key 41 true/gm) || []).length === 1 && !/^key (79|80|81|82|40) /m.test(out), "the panel's keys stayed here");
  check.kill();
  await wait(300);
  const inputs = out.split("\n").filter((l) => l.startsWith("input Pointer"));
  inputs.forEach((l) => console.log("  " + l.trim()));
  ok(inputs.some((l) => /buttons: 1/.test(l)), "a press reaches the computer as the left button");
  ok(inputs.some((l) => /x: 327[5-7][0-9], y: 327[5-7][0-9]/.test(l)), "the middle of the TV is the middle of the computer's picture");
  ok(inputs.some((l) => /wheel: 120/.test(l)), "the wheel reaches it");
  if (errors.length) { console.log("page errors: " + errors.join(" | ")); failed++; }
  browser.kill();
  server.close();
  setTimeout(() => { try { fs.rmSync(profile, { recursive: true, force: true }); } catch (_) {} process.exit(failed ? 1 : 0); }, 800);
})();
