// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Starts the screen on a TV whose apps dial out (LG webOS, Hisense VIDAA, Titan OS, VIZIO OS): the receiver
// (core.wasm), the connect-out network part (net.js: this TV dials the computers), Media Source pictures, the resting
// screen and the remote. What differs between the TVs is platform.js's (TvPlatform).
"use strict";

(async () => {
  const P = TvPlatform;
  Ui.init();
  if (P.ready) await P.ready();
  const store = {
    get(k) { try { return localStorage.getItem(k); } catch (_) { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch (_) {} },
  };
  const param = P.param;

  // This TV's address, to look for computers on its network: the TV says it, or WebRTC does; else the networks homes
  // use most are tried, and an address typed in the settings always is.
  const ip = (await P.ip()) || (await ConnectOut.localAddress());

  let added = [];
  try { added = JSON.parse(store.get("screen.computers") || "[]"); } catch (_) {}
  // Checks in a browser: ?computer=127.0.0.1:54334 dials that one too.
  const extra = param("computer");
  const net = ConnectOut.ConnectOut({ ip, addresses: extra ? added.concat([extra]) : added, guess: param("noscan") === null,
    scan: param("noscan") === null });
  let app = null;
  const real = Player.create({ delay: (i, us) => app && app.delay(i, us), decoderFailed: (i) => app && app.decoderFailed(i) });
  // Checks in a browser without H.264 (Chromium's own builds): ?nopicture takes the frames without showing them.
  const player = param("nopicture") !== null
    ? Object.assign({}, real, { start: () => true, frame: () => {} })
    : real;
  const uhd = screen.width >= 3840;
  const [w, h] = uhd ? [3840, 2160] : [1920, 1080];
  const pads = (() => { try { return typeof navigator.getGamepads === "function" && !!navigator.getGamepads(); } catch (_) { return false; } })();
  const caps = { decode: [{ codec: "h264", max_w: w, max_h: h, max_fps: 60, hw: true }], display: { w, h, refresh: [60] },
    audio_channels: 2, keyboard: true, controllers: pads ? 4 : 0 };
  Ui.notListed("Not listed? Add the computer by its address");
  // Where the TV reads the screen aloud (VIZIO, Titan): what the resting screen says, as it changes.
  let ui = Ui;
  if (P.speak) {
    let name = "";
    ui = Object.assign({}, Ui, {
      name(n) { name = n; Ui.name(n); },
      pin(p) {
        Ui.pin(p);
        P.speak(p ? "Type this PIN on the computer: " + p.split("").join(" ") : "This screen is " + name + ". On your computer, open Omninput, then Screens.");
      },
      problem(t) { Ui.problem(t); if (t) P.speak(t); },
    });
  }
  app = Screen.App(await coreExports(), { net, ui, player, sound: Sound, storage: store }, caps, P.name);
  app.start(0);
  // Checks in a browser: ?pair shows a PIN at once (no remote to press OK with).
  if (param("pair") !== null) app.pair();

  // Leaving: at rest, Back leaves the app (on Titan OS after asking); the remote's Exit key always does.
  function leave() {
    app.goodbye();
    P.exit();
  }
  const asking = (() => {
    const box = document.createElement("div");
    box.id = "leave";
    box.style.cssText = "position:fixed;inset:0;display:none;align-items:center;justify-content:center;background:rgba(5,9,13,.72);z-index:20";
    box.innerHTML = '<div style="width:520px;padding:28px;background:#121c25;border:1px solid rgba(255,255,255,.12);border-radius:18px;color:#e8eef3;font:24px/1.4 system-ui,sans-serif">' +
      '<div style="font-size:30px;margin-bottom:18px">Leave Omninput Screen?</div>' +
      '<div style="display:flex;gap:12px"><div class="choice" data-leave="1">Leave</div><div class="choice">Stay</div></div></div>';
    document.body.appendChild(box);
    let focus = 0;
    const choices = () => Array.from(box.querySelectorAll(".choice"));
    const paint = () => choices().forEach((c, i) => {
      c.style.cssText = "flex:1;text-align:center;padding:14px 18px;border-radius:12px;border:2px solid " +
        (i === focus ? "#2ee0a4;background:rgba(46,224,164,.12)" : "transparent;background:rgba(255,255,255,.05)");
    });
    return {
      open() { focus = 0; paint(); box.style.display = "flex"; },
      isOpen: () => box.style.display === "flex",
      /** A key while it's open: OK chooses, Left and Right move, Back stays. */
      key(code) {
        if (code === 37 || code === 39) { focus = 1 - focus; paint(); return; }
        box.style.display = "none";
        if (code === 13 && focus === 0) leave();
      },
    };
  })();

  // The remote: OK held makes a meeting room's screen (at rest) or moves the keys to the next computer (several
  // showing); Back held in a meeting room sends the focused presenter away. A short press does what it always does.
  const LONG_MS = 700;
  let held = null;
  const isBack = (c) => P.backs.includes(c);
  const usage = (e) => (P.usage && P.usage(e)) || Keys.usage(e);
  const holdable = (c) => (c === 13 && (!app.showing() || app.tiles() > 1)) || (isBack(c) && app.showing() && app.room());
  function longPress(c) {
    if (!app.showing()) { if (c === 13) app.setRoom(!app.room()); }
    else if (c === 13) app.focusNext();
    else if (isBack(c)) app.endFocused();
  }
  function act(what, value) {
    if (what === "rename") app.rename(value);
    else if (what === "forget") app.forgetAll();
    else if (what === "room") app.setRoom(!app.room());
    else if (what === "addhost" && value && value.trim()) {
      const a = net.add(value);
      if (!added.includes(a)) {
        added.push(a);
        store.set("screen.computers", JSON.stringify(added));
      }
    }
  }
  addEventListener("keydown", (e) => {
    Ui.wake();
    if (P.exits.includes(e.keyCode)) { e.preventDefault(); leave(); return; }
    if (asking.isOpen()) { asking.key(isBack(e.keyCode) ? 0 : e.keyCode); e.preventDefault(); return; }
    if (Ui.settingsOpen()) {
      if (Ui.settingsKey(isBack(e.keyCode) ? 10009 : e.keyCode, act)) e.preventDefault();
      return;
    }
    if (held && held.code === e.keyCode) { e.preventDefault(); return; }
    if (holdable(e.keyCode)) {
      const hh = { code: e.keyCode, long: false, timer: 0 };
      hh.timer = setTimeout(() => { hh.long = true; longPress(hh.code); }, LONG_MS);
      held = hh;
      e.preventDefault();
      return;
    }
    if (!app.showing()) {
      // The version as build.sh writes it into webOS's appinfo.json.
      if (e.keyCode === 40) Ui.openSettings({ paired: app.paired(), about: [["Version", "1.0.0"]] });
      else if (isBack(e.keyCode)) {
        if (P.confirmExit) asking.open();
        else leave();
      } else return;
      e.preventDefault();
      return;
    }
    const u = usage(e);
    if (u) { app.key(u, true, Keys.modifiers(e)); e.preventDefault(); }
  });
  addEventListener("keyup", (e) => {
    if (held && held.code === e.keyCode) {
      const hh = held;
      held = null;
      clearTimeout(hh.timer);
      e.preventDefault();
      if (hh.long) return;
      if (!app.showing()) { if (hh.code === 13) app.pair(); return; }
      const u = usage(e);
      if (u) { app.key(u, true, 0); app.key(u, false, 0); }
      return;
    }
    const u = usage(e);
    if (app.showing() && u) { app.key(u, false, Keys.modifiers(e)); e.preventDefault(); }
  });
  // Game controllers, polled each frame while a computer shows.
  if (pads) {
    const poll = () => {
      if (app.showing()) {
        let n = 0;
        for (const g of navigator.getGamepads() || []) if (g && g.connected && n < 4) app.pad(Screen.padOf(g, n++));
      }
      requestAnimationFrame(poll);
    };
    requestAnimationFrame(poll);
  }
  document.addEventListener("visibilitychange", () => (document.hidden ? app.goodbye() : app.announce()));

  async function coreExports() {
    let instance;
    const env = { odp_random: (p, n) => crypto.getRandomValues(new Uint8Array(instance.exports.memory.buffer, p, n)) };
    const bytes = await new Promise((resolve, reject) => {
      const x = new XMLHttpRequest();
      x.open("GET", "core.wasm");
      x.responseType = "arraybuffer";
      x.onload = () => (x.response ? resolve(x.response) : reject(new Error("core.wasm is empty")));
      x.onerror = () => reject(new Error("core.wasm didn't load"));
      x.send();
    });
    instance = (await WebAssembly.instantiate(bytes, { env })).instance;
    return instance.exports;
  }
})();
