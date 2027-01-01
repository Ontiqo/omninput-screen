// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The Titan OS or VIZIO OS site in the Chromium versions those TVs ship, as the TV runs it: the page from a web address
// on the internet (plain http, http://tv.example, a public address to Chromium) dialling a computer on the home network
// (odp-check --out, a private address to Chromium), with the TV's user agent and stand-ins for what the TV gives the
// page (Titan: SmartTvA_API and the Titan SDK; VIZIO: the companion library on 127.0.0.1:12345). Its PIN is read and
// the remote's keys pressed over the DevTools protocol; then Back at rest is pressed and the app must leave as the TV
// wants (Titan: after asking; VIZIO: at once, and on Exit).
//
// node test/hosted.js <titan|vizio> <site folder | http://address/> [chrome.exe ...]
//   Given an address (the deployed site, http://titan.omninput.tv/), the page comes from there, as on a TV; EDGE_IP
//   sends its host name to that address (before the name resolves everywhere).
//   With no browsers given: every chrome.exe under CHROMIUM_DIR (default ../../../chromium-old), each folder name
//   saying which version it is (84, 112, cft-122, cft-128 ...). Builds without H.264 take the frames without showing
//   them (?nopicture); Synced is then skipped by odp-check's rules and reported as such.
"use strict";
const { spawn } = require("child_process");
const http = require("http");
const fs = require("fs");
const path = require("path");
const os = require("os");

const [platform, dir, ...given] = process.argv.slice(2);
if (!["titan", "vizio"].includes(platform) || !dir) {
  console.error("usage: node test/hosted.js <titan|vizio> <site folder> [chrome.exe ...]");
  process.exit(2);
}
const odpDir = process.env.ODP_DIR || path.join(__dirname, "..", "..", "..", "odp");
let odpCheck = path.join(odpDir, "target", "debug", "odp-check");
if (!fs.existsSync(odpCheck)) odpCheck += ".exe";
const chromiumDir = process.env.CHROMIUM_DIR || path.join(__dirname, "..", "..", "..", "chromium-old");
const browsers = given.length ? given : fs.readdirSync(chromiumDir).flatMap((d) =>
  ["chrome-win/chrome.exe", "chrome-win64/chrome.exe", "chrome-linux/chrome", "chrome-linux64/chrome"]
    .map((f) => path.join(chromiumDir, d, f)).filter((f) => fs.existsSync(f)));

// The TVs' own user agents (Titan's User Agents guide; a VIZIO OS 1.8 TV's own request), with the Chrome version
// replaced by the one under test.
const UA = {
  titan: (v) => `Mozilla/5.0 (Linux armv7l) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${v} Safari/537.36 OPR/46.0.2207.0 OMI/4.24, TV_NT72690_2025_4K /0.0.0 (Philips, 55PUS8500, wired) CE-HTML/1.0 NETTV/4.6.0.8 SignOn/2.0 SmartTvA/5.0.0 TitanOS/3.0 en Ginga`,
  vizio: (v) => `Mozilla/5.0 (X11; Linux aarch64) AppleWebKit/537.36 (KHTML, like Gecko) VIZIO M65Q6-L4 VIZIO SmartCast/1.8.1657.1; AppleWebKit/537.36 Chrome/${v} (Conjure/128.1.8)`,
};
// What the TV gives the page, before any of the page's scripts. Calls are recorded in window.__tv.
const TITAN_STANDIN = `window.__tv = { exits: 0, spoken: [] };
  window.SmartTvA_API = { exit() { window.__tv.exits++; } };
  window.TitanSDK = { deviceInfo: { getKeyCodes: async () => ({ BACK: { keyCode: 8 } }), getDeviceInfo: async () => ({ Channel: { brand: "Philips" } }) },
    accessibility: { isTTSSupported: async () => true, startSpeaking(t) { window.__tv.spoken.push(t); }, stopSpeaking() {} } };`;
// SLOW_TV=<ms>: a player like a 2025 Philips's, which refuses speeds near 1 and takes that long over each jump, starting
// again at every new one (Titan's testers saw the picture stop for good, 1 January 2027).
const SLOW_TV = Number(process.env.SLOW_TV || 0);
const slowPlayer = `(() => { const P = HTMLMediaElement.prototype, d = (n) => Object.getOwnPropertyDescriptor(P, n);
  const time = d("currentTime"), rate = d("playbackRate"), seeking = d("seeking"), ready = d("readyState"), play = P.play;
  Object.defineProperty(P, "playbackRate", { get() { return rate.get.call(this); }, set(r) {
    if (r !== 1) throw new DOMException("The provided playback rate (" + r + ") is not in the supported playback range.", "NotSupportedError"); rate.set.call(this, r); } });
  Object.defineProperty(P, "currentTime", { get() { return this.__to ? this.__to[0] : time.get.call(this); }, set(t) {
    if (this.__to) clearTimeout(this.__to[1]);
    this.pause(); window.__jumps = (window.__jumps || 0) + 1;
    this.__to = [t, setTimeout(() => { this.__to = null; time.set.call(this, t); play.call(this).catch(() => {}); }, ${SLOW_TV})]; } });
  Object.defineProperty(P, "seeking", { get() { return !!this.__to || seeking.get.call(this); } });
  Object.defineProperty(P, "readyState", { get() { return this.__to ? 1 : ready.get.call(this); } });
  P.play = function () { return this.__to ? Promise.resolve() : play.call(this); }; })();`;
const VIZIO_LIBRARY = `window.__tv = window.__tv || { exits: 0, spoken: [] };
  window.VIZIO = { exitApplication() { window.__tv.exits++; }, Chromevox: { play(t) { window.__tv.spoken.push(t); } } };
  document.dispatchEvent(new Event("VIZIO_LIBRARY_DID_LOAD"));
  document.dispatchEvent(new Event("VIZIO_TTS_ENABLED"));`;

const types = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".wasm": "application/wasm", ".png": "image/png", ".bin": "application/octet-stream" };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const serve = (handler, port) => new Promise((resolve, reject) => {
  const s = http.createServer(handler);
  s.on("error", reject);
  s.listen(port || 0, "127.0.0.1", () => resolve(s));
});

const remote = /^https?:\/\//.test(dir) ? new URL(dir) : null;

async function run(chrome) {
  const site = remote ? null : await serve((req, res) => {
    const f = path.join(dir, decodeURIComponent(req.url.split("?")[0]).replace(/^\/$/, "/index.html"));
    fs.readFile(f, (err, b) => {
      if (err) { res.writeHead(404); return res.end(); }
      res.writeHead(200, { "Content-Type": types[path.extname(f)] || "application/octet-stream" });
      res.end(b);
    });
  });
  // VIZIO's library where the TV serves it (127.0.0.1:12345).
  let library = null;
  if (platform === "vizio") {
    library = await serve((req, res) => {
      res.writeHead(req.url === "/scfs/cl/js/vizio-companion-lib.js" ? 200 : 404, { "Content-Type": "text/javascript" });
      res.end(req.url === "/scfs/cl/js/vizio-companion-lib.js" ? VIZIO_LIBRARY : "");
    }, 12345).catch(() => null);
    if (!library) return { chrome, ok: false, lines: ["FAIL 127.0.0.1:12345 is taken (the companion library's stand-in)"] };
  }
  const web = site ? site.address().port : 0;
  const odpPort = 54500 + Math.floor(Math.random() * 300);
  const debug = 9300 + Math.floor(Math.random() * 300);
  const profile = fs.mkdtempSync(path.join(os.tmpdir(), "odp-hosted-"));
  const browser = spawn(chrome, ["--headless", "--disable-gpu", `--remote-debugging-port=${debug}`, `--user-data-dir=${profile}`,
    "--no-first-run", "--autoplay-policy=no-user-gesture-required",
    // tv.example is "on the internet"; the computer (odp-check, 127.0.0.1:odpPort) is "on the home network".
    `--host-resolver-rules=MAP tv.example 127.0.0.1, MAP sdk.titanos.tv ~NOTFOUND` +
      (remote && process.env.EDGE_IP ? `, MAP ${remote.hostname} ${process.env.EDGE_IP}` : ""),
    `--ip-address-space-overrides=` + (site ? `127.0.0.1:${web}=public,` : "") + `127.0.0.1:${odpPort}=private`,
    // VIZIO's apps load the companion library from 127.0.0.1 (a "local" address). Chromium 94 and later refuse that to a
    // page from a public http address (Private Network Access; README); the run assumes the TV lets its own library
    // through, as every VIZIO app needs it. Without this the app still casts, without VIZIO's exit and reading aloud.
    ...(platform === "vizio" && process.env.STOCK_PNA === undefined ? ["--disable-features=BlockInsecurePrivateNetworkRequests"] : []),
    "about:blank"], { stdio: "ignore" });
  const lines = [];
  let ok = false;
  try {
    let page = null, version = "";
    for (let i = 0; i < 75 && !page; i++) {
      await wait(200);
      try {
        version = (await (await fetch(`http://127.0.0.1:${debug}/json/version`)).json()).Browser;
        page = (await (await fetch(`http://127.0.0.1:${debug}/json`)).json()).find((t) => t.type === "page");
      } catch (_) {}
    }
    if (!page) throw new Error("the browser didn't start");
    const cdp = new WebSocket(page.webSocketDebuggerUrl);
    await new Promise((r) => (cdp.onopen = r));
    let id = 0;
    const pending = new Map(), errors = [];
    cdp.onmessage = (m) => {
      const v = JSON.parse(m.data);
      if (v.id && pending.has(v.id)) { pending.get(v.id)(v.result || {}); pending.delete(v.id); }
      if (v.method === "Runtime.exceptionThrown") errors.push(v.params.exceptionDetails.exception ? v.params.exceptionDetails.exception.description : v.params.exceptionDetails.text);
    };
    const send = (method, params = {}) => new Promise((r) => { const n = ++id; pending.set(n, r); cdp.send(JSON.stringify({ id: n, method, params })); });
    const evaluate = async (e) => ((await send("Runtime.evaluate", { expression: e, returnByValue: true, awaitPromise: true })).result || {}).value;
    const key = async (code, name) => {
      for (const type of ["rawKeyDown", "keyUp"]) await send("Input.dispatchKeyEvent", { type, key: name, code: name, windowsVirtualKeyCode: code, nativeVirtualKeyCode: code });
    };
    const full = version.replace(/^.*?\//, "");
    const h264 = await evaluate("!!(window.MediaSource && MediaSource.isTypeSupported('video/mp4; codecs=\"avc1.640033\"'))");
    await send("Runtime.enable");
    await send("Page.enable");
    await send("Network.enable");
    await send("Network.setUserAgentOverride", { userAgent: UA[platform](full) });
    if (platform === "titan") await send("Page.addScriptToEvaluateOnNewDocument", { source: TITAN_STANDIN });
    if (SLOW_TV) await send("Page.addScriptToEvaluateOnNewDocument", { source: slowPlayer });
    const query = `?pair&noscan&computer=127.0.0.1:${odpPort}` + (h264 ? "" : "&nopicture");
    await send("Page.navigate", { url: remote ? remote.origin + remote.pathname + query : `http://tv.example:${web}/${query}` });
    let pin = "";
    for (let i = 0; i < 75 && !/^\d{3} \d{3}$/.test(pin); i++) { await wait(200); pin = (await evaluate("(document.getElementById('pin')||{}).textContent||''")) || ""; }
    const env = await evaluate("JSON.stringify({secure: window.isSecureContext, ua: /TitanOS|SmartCast/.test(navigator.userAgent), name: document.getElementById('name').textContent})");
    lines.push(`${path.basename(path.dirname(path.dirname(chrome)))} | ${version} | H.264 in Media Source: ${h264} | ${env}`);
    if (!pin) throw new Error("no PIN; errors: " + errors.join(" | "));
    const spoke = await evaluate("JSON.stringify(window.__tv && window.__tv.spoken)");
    const check = spawn(odpCheck, ["--out", pin.replace(" ", ""), "--port", String(odpPort), "--key", "25"]);
    let out = "";
    check.stdout.on("data", (d) => (out += d));
    check.stderr.on("data", (d) => (out += d));
    // The remote's Right, now and then, for the Interactive check.
    const keys = setInterval(() => key(39, "ArrowRight"), 3000);
    const code = await new Promise((r) => check.on("close", r));
    clearInterval(keys);
    lines.push(...out.trim().split("\n").filter((l) => /^(pass|FAIL|skip)|odp\//.test(l)).map((l) => "  " + l.trim())
      .map((l) => (!h264 && /FAIL\s+Synced/.test(l) ? l.replace("FAIL", "skip") + " (no H.264 in this build: the picture isn't decoded)" : l)));
    // Read aloud: the PIN, while it showed.
    const spokePin = JSON.parse(spoke || "[]").some((t) => t.replace(/\D/g, "") === pin.replace(" ", ""));
    lines.push(`  ${spokePin ? "pass" : "FAIL"}  TV         the PIN read aloud (${platform === "titan" ? "Titan SDK" : "VIZIO ChromeVox"})`);
    // "Try it without a computer" (Titan): Right starts it, the arrows, OK and Back work in it, Back at its first screen
    // ends it; and from the settings too.
    let tried = true;
    if (platform === "titan" && h264) {
      const seen = [];
      const look = async () => JSON.parse(await evaluate(`(() => { const v = document.getElementById("picture");
        const c = document.createElement("canvas"); c.width = 64; c.height = 36; const x = c.getContext("2d");
        let sum = 0; try { x.drawImage(v, 0, 0, 64, 36); for (const b of x.getImageData(0, 0, 64, 36).data) sum = (sum * 31 + b) >>> 0; } catch (_) {}
        return JSON.stringify({ on: document.body.classList.contains("showing"), t: v.currentTime, w: v.videoWidth, q: v.getVideoPlaybackQuality().droppedVideoFrames, sum }); })()`));
      await wait(500);
      await key(39, "ArrowRight");
      await wait(2500);
      const a = await look();
      await wait(1000);
      const b = await look();
      for (const [code, name] of [[39, "ArrowRight"], [40, "ArrowDown"], [13, "Enter"]]) { await key(code, name); await wait(700 + 2 * SLOW_TV); seen.push(await look()); }
      await key(8, "Backspace");
      await wait(700 + 2 * SLOW_TV);
      const back = await look();
      await key(8, "Backspace");
      await wait(400);
      const end = await look();
      const plays = a.on && a.w === 1920 && Math.abs(b.t - a.t - 1) < 0.25;
      const moves = seen.every((s) => s.on) && new Set([b.sum].concat(seen.map((s) => s.sum))).size === 4 && back.on && !end.on;
      for (const [code, name] of [[40, "ArrowDown"], [40, "ArrowDown"], [40, "ArrowDown"], [40, "ArrowDown"], [13, "Enter"]]) await key(code, name);
      await wait(1500);
      const again = await look();
      await key(8, "Backspace");
      await wait(400);
      const asked = await evaluate("getComputedStyle(document.getElementById('leave')).display");
      tried = plays && moves && again.on && !(await look()).on && asked === "none";
      lines.push(`  ${tried ? "pass" : "FAIL"}  TV         Try it without a computer: plays (${a.w} wide, ${(b.t - a.t).toFixed(2)} s in 1 s, ${b.q} dropped), arrows, OK and Back` +
        (tried ? "" : " " + JSON.stringify({ a, b, seen, back, end, again, asked })));
    } else if (platform === "titan") lines.push("  skip  TV         Try it without a computer (no H.264 in this build)");
    // Leaving, at rest.
    await wait(500);
    let left = false;
    if (platform === "titan") {
      await key(8, "Backspace");
      await wait(200);
      const asked = await evaluate("getComputedStyle(document.getElementById('leave')).display !== 'none' && document.getElementById('leave').textContent");
      await key(13, "Enter");
      await wait(200);
      left = /Leave Omninput Screen\?/.test(asked || "") && (await evaluate("window.__tv.exits")) === 1;
      lines.push(`  ${left ? "pass" : "FAIL"}  TV         Back at rest asks "Leave Omninput Screen?", OK leaves (SmartTvA_API.exit)`);
    } else {
      await key(8, "Backspace");
      await wait(200);
      const back = await evaluate("window.__tv.exits");
      await key(27, "Escape");
      await wait(200);
      left = back === 1 && (await evaluate("window.__tv.exits")) === 2;
      lines.push(`  ${left ? "pass" : "FAIL"}  TV         Back at rest and Exit leave (VIZIO.exitApplication)`);
    }
    if (errors.length) lines.push("  page errors: " + errors.join(" | "));
    ok = code === 0 && !errors.length && spokePin && tried && left;
  } catch (e) {
    lines.push("FAIL " + e.message);
  }
  browser.kill();
  if (site) site.close();
  if (library) library.close();
  await wait(800);
  try { fs.rmSync(profile, { recursive: true, force: true }); } catch (_) {}
  return { chrome, ok, lines };
}

(async () => {
  if (!browsers.length) { console.log("no browsers found under " + chromiumDir); process.exit(2); }
  let failed = 0;
  for (const b of browsers) {
    const r = await run(b);
    console.log(r.lines.join("\n"));
    if (!r.ok) failed++;
  }
  console.log(failed ? `${failed} of ${browsers.length} failed` : `all ${browsers.length} passed`);
  process.exit(failed ? 1 : 0);
})();
