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
    audio_channels: 2, keyboard: true, pointer: !!P.pointer, controllers: pads ? 4 : 0 };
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
      /** A click on one of its choices: that one, chosen. True if it was one. */
      click(el) {
        const i = choices().indexOf(el && el.closest ? el.closest(".choice") : null);
        if (i < 0) return false;
        focus = i;
        this.key(13);
        return true;
      },
      /** A key while it's open: OK chooses, Left and Right move, Back stays. */
      key(code) {
        if (code === 37 || code === 39) { focus = 1 - focus; paint(); return; }
        box.style.display = "none";
        if (code === 13 && focus === 0) leave();
      },
    };
  })();

  // The remote: OK held makes a meeting room's screen (at rest) or moves the keys to the next computer (several
  // showing); Back held while a computer shows brings this screen's panel. A short press does what it always does.
  // This screen's panel over the focused computer's picture (SCREENS.md): Back held, or Ctrl+Alt+Home on a keyboard.
  function openHere() {
    app.letGo();
    Ui.openHere({ get: () => app.here(), set: (later, inStep) => app.setHere(later, inStep), stop: () => app.endFocused(), say: P.speak }, app.room());
  }

  const LONG_MS = 700;
  let held = null;
  let swallow = 0; // the panel's last key: its let go is the panel's too
  const isBack = (c) => P.backs.includes(c);
  const usage = (e) => (P.usage && P.usage(e)) || Keys.usage(e);
  const holdable = (c) => (c === 13 && (!app.showing() || app.tiles() > 1)) || (isBack(c) && app.showing());
  function longPress(c) {
    if (!app.showing()) { if (c === 13) app.setRoom(!app.room()); }
    else if (c === 13) app.focusNext();
    else if (isBack(c)) openHere();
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
  // The Magic Remote's pointer (LG): while it shows, OK clicks where it points (webOS sends the click), so OK as a key
  // is left alone then; Up, Down, Back and the rest still work as keys.
  let cursor = false;
  document.addEventListener("cursorStateChange", (e) => { cursor = !!(e.detail && e.detail.visibility); });
  const pointerOk = (e) => cursor && e.keyCode === 13 && !Ui.renaming();

  addEventListener("keydown", (e) => {
    Ui.wake();
    if (pointerOk(e)) return;
    if (P.exits.includes(e.keyCode)) { e.preventDefault(); leave(); return; }
    if (asking.isOpen()) { asking.key(isBack(e.keyCode) ? 0 : e.keyCode); e.preventDefault(); return; }
    if (Ui.settingsOpen()) {
      if (Ui.settingsKey(isBack(e.keyCode) ? 10009 : e.keyCode, act)) e.preventDefault();
      return;
    }
    if (held && held.code === e.keyCode) { e.preventDefault(); return; }
    if (Ui.hereOpen()) {
      Ui.hereKey(isBack(e.keyCode) ? 10009 : e.keyCode);
      swallow = e.keyCode;
      e.preventDefault();
      return;
    }
    if (app.showing() && e.code === "Home" && e.ctrlKey && e.altKey) { openHere(); e.preventDefault(); return; }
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
    if (pointerOk(e) && !(held && held.code === 13)) return;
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
    if (Ui.hereOpen() || swallow === e.keyCode) {
      if (swallow === e.keyCode) swallow = 0;
      e.preventDefault();
      return;
    }
    const u = usage(e);
    if (app.showing() && u) { app.key(u, false, Keys.modifiers(e)); e.preventDefault(); }
  });
  // The pointer. At rest a click is OK (a PIN) and the footer opens the settings; in the settings and the leave box it
  // points at a line and clicks it; while computers show, it goes to the focused one as its mouse (a press on another
  // computer's picture focuses that one first).
  if (P.pointer) {
    let buttons = 0, topHeld = 0, panelClick = false;
    const bit = (b) => (b === 0 ? 1 : b === 2 ? 2 : b === 1 ? 4 : 0);
    // Which picture the pointer is over and where in it (0..65535), allowing for the picture's bars.
    const at = (e) => {
      for (const v of document.querySelectorAll("#tiles video")) {
        if (v.style.display === "none") continue;
        const r = v.getBoundingClientRect();
        if (e.clientX < r.left || e.clientX >= r.right || e.clientY < r.top || e.clientY >= r.bottom) continue;
        const vw = v.videoWidth || 16, vh = v.videoHeight || 9;
        const s = Math.min(r.width / vw, r.height / vh), w = vw * s, h = vh * s;
        const n = (d, len) => Math.max(0, Math.min(65535, Math.round((d / len) * 65535)));
        return { video: v, index: Number(v.id.replace("picture", "") || 0),
          x: n(e.clientX - (r.left + (r.width - w) / 2), w), y: n(e.clientY - (r.top + (r.height - h) / 2), h) };
      }
      return null;
    };
    const send = (e, wheel) => {
      const p = at(e);
      if (p && (app.tiles() < 2 || p.video.classList.contains("focused"))) app.pointer(p.x, p.y, buttons, wheel || 0);
    };
    addEventListener("mousemove", (e) => {
      Ui.wake();
      if (Ui.hereOpen()) Ui.herePoint(e);
      else if (app.showing()) send(e);
      else if (Ui.settingsOpen()) Ui.settingsPoint(e.target);
    });
    addEventListener("mousedown", (e) => {
      panelClick = Ui.hereOpen();
      if (!app.showing() || panelClick) return;
      // Held at the middle of the top edge: this screen's panel, as a finger does on a tablet.
      if (e.button === 0 && e.clientY < innerHeight / 12 && Math.abs(e.clientX - innerWidth / 2) < innerWidth / 4) {
        topHeld = setTimeout(() => { buttons = 0; send(e); panelClick = false; openHere(); }, LONG_MS);
      }
      const p = at(e);
      if (p && app.tiles() > 1 && !p.video.classList.contains("focused")) { app.focusTile(p.index); return; }
      buttons |= bit(e.button);
      send(e);
      e.preventDefault();
    });
    addEventListener("mouseup", (e) => {
      clearTimeout(topHeld);
      if (!app.showing() || !(buttons & bit(e.button))) return;
      buttons &= ~bit(e.button);
      send(e);
      e.preventDefault();
    });
    addEventListener("wheel", (e) => {
      if (Ui.hereOpen()) Ui.hereKey(e.deltaY < 0 ? 38 : 40);
      else if (app.showing()) send(e, e.deltaY < 0 ? 120 : e.deltaY > 0 ? -120 : 0);
      else if (Ui.settingsOpen()) Ui.settingsKey(e.deltaY < 0 ? 38 : 40, act);
      e.preventDefault();
    }, { passive: false });
    addEventListener("click", (e) => {
      Ui.wake();
      if (Ui.hereOpen()) { if (panelClick) Ui.herePoint(e, true); return; }
      if (app.showing() || panelClick) return;
      if (asking.isOpen()) { asking.click(e.target); return; }
      if (Ui.settingsOpen()) {
        if (Ui.settingsPoint(e.target)) Ui.settingsKey(13, act);
        return;
      }
      if (e.target.closest && e.target.closest("#footer")) Ui.openSettings({ paired: app.paired(), about: [["Version", "1.0.0"]] });
      else app.pair();
    });
  }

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
