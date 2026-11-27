// Starts the screen on an LG (webOS) or Hisense (VIDAA) TV: the receiver (core.wasm), the connect-out network part
// (net.js: this TV dials the computers), Media Source pictures, the resting screen and the remote.
"use strict";

(async () => {
  Ui.init();
  const store = {
    get(k) { try { return localStorage.getItem(k); } catch (_) { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch (_) {} },
  };
  // LG's own browser says "Web0S" (webOSTV.js, shipped in the package, defines webOS anywhere).
  // A check's options: from the address (?pair, ?computer=…, ?nopicture) or, on webOS, its launch parameters
  // (ares-launch -p '{"pair":true}', the TV Simulator's second argument).
  let launch = {};
  try { launch = JSON.parse((window.PalmSystem && window.PalmSystem.launchParams) || "{}") || {}; } catch (_) {}
  const param = (k) => (k in launch ? String(launch[k]) : new URLSearchParams(location.search).get(k));
  const lg = /Web0S|webOS/.test(navigator.userAgent) && !!(window.webOS && window.webOS.service);
  const platform = lg ? "LG TV" : /VIDAA|Hisense/i.test(navigator.userAgent) ? "Hisense TV" : "TV";

  // This TV's address, to look for computers on its network: LG's connection manager says it; elsewhere only an
  // address typed in the settings finds a computer.
  const ip = await new Promise((resolve) => {
    if (!lg) return resolve(0);
    const done = setTimeout(() => resolve(0), 3000);
    try {
      webOS.service.request("luna://com.palm.connectionmanager", {
        method: "getStatus",
        onSuccess: (r) => {
          clearTimeout(done);
          const a = (r.wired && r.wired.ipAddress) || (r.wifi && r.wifi.ipAddress) || "";
          resolve(/^\d+\.\d+\.\d+\.\d+$/.test(a) ? a.split(".").reduce((x, y) => x * 256 + Number(y), 0) >>> 0 : 0);
        },
        onFailure: () => { clearTimeout(done); resolve(0); },
      });
    } catch (_) {
      clearTimeout(done);
      resolve(0);
    }
  });

  let added = [];
  try { added = JSON.parse(store.get("screen.computers") || "[]"); } catch (_) {}
  // Checks in a browser: ?computer=127.0.0.1:54334 dials that one too.
  const extra = param("computer");
  const net = ConnectOut.ConnectOut({ ip, addresses: extra ? added.concat([extra]) : added });
  let app = null;
  const real = Player.create({ delay: (i, us) => app && app.delay(i, us), decoderFailed: (i) => app && app.decoderFailed(i) });
  // Checks in a browser without H.264 (Chromium's own builds): ?nopicture takes the frames without showing them.
  const player = param("nopicture") !== null
    ? Object.assign({}, real, { start: () => true, frame: () => {} })
    : real;
  const uhd = screen.width >= 3840;
  const [w, h] = uhd ? [3840, 2160] : [1920, 1080];
  const caps = { decode: [{ codec: "h264", max_w: w, max_h: h, max_fps: 60, hw: true }], display: { w, h, refresh: [60] },
    audio_channels: 2, keyboard: true, controllers: typeof navigator.getGamepads === "function" ? 4 : 0 };
  Ui.notListed("Not listed? Add the computer by its address");
  app = Screen.App(await coreExports(), { net, ui: Ui, player, sound: Sound, storage: store }, caps, platform);
  app.start(0);
  // Checks in a browser: ?pair shows a PIN at once (no remote to press OK with).
  if (param("pair") !== null) app.pair();

  // The remote: OK held makes a meeting room's screen (at rest) or moves the keys to the next computer (several
  // showing); Back held in a meeting room sends the focused presenter away. A short press does what it always does.
  const BACKS = [461, 10009, 27, 8];
  const LONG_MS = 700;
  let held = null;
  const isBack = (c) => BACKS.includes(c);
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
      if (e.keyCode === 40) Ui.openSettings();
      else if (isBack(e.keyCode)) {
        app.goodbye();
        try { if (lg) webOS.platformBack(); else window.close(); } catch (_) {}
      } else return;
      e.preventDefault();
      return;
    }
    const u = Keys.usage(e);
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
      const u = Keys.usage(e);
      if (u) { app.key(u, true, 0); app.key(u, false, 0); }
      return;
    }
    const u = Keys.usage(e);
    if (app.showing() && u) { app.key(u, false, Keys.modifiers(e)); e.preventDefault(); }
  });
  // Game controllers, polled each frame while a computer shows.
  if (typeof navigator.getGamepads === "function") {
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
