// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Starts the screen on the TV: the receiver (core.wasm), the TV's sockets and player (tv.js), the resting screen and
// the remote.
"use strict";

(async () => {
  Ui.init();
  const store = {
    get(k) { try { return localStorage.getItem(k); } catch (_) { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch (_) {} },
  };
  const webapis = window.webapis;
  const call = (f) => { try { return f(); } catch (_) { return undefined; } };

  // This TV's address (the native module also finds it; Samsung's own API knows it first).
  const ipText = call(() => webapis.network.getIp());
  const ip = /^\d+\.\d+\.\d+\.\d+$/.test(ipText || "") ? ipText.split(".").reduce((a, b) => (a * 256) + Number(b), 0) : 0;
  const uhd = !!call(() => webapis.productinfo.isUdPanelSupported());
  const [w, h] = uhd ? [3840, 2160] : [1920, 1080];

  let app = null;
  const appRef = { delay: (i, us) => app && app.delay(i, us), decoderFailed: (i) => app && app.decoderFailed(i) };
  let native = false;
  try {
    await Native.load();
    native = true;
  } catch (e) {
    console.warn(e);
  }
  if (!native) {
    Ui.problem("Couldn't start listening for computers: this TV's sockets didn't start.");
    return;
  }
  const player = Native.player(appRef);
  const decode = [{ codec: "h264", max_w: w, max_h: h, max_fps: 60, hw: true }];
  // HEVC through the WASM Player (in hardware on every Samsung TV that has it).
  if (player.level > 0) decode.push({ codec: "hevc", max_w: w, max_h: h, max_fps: 60, hw: true });
  // Game controllers (Bluetooth or USB on the TV) go to a computer that takes them as controllers (ODP 1.1).
  const pads = typeof navigator.getGamepads === "function";
  const caps = { decode, display: { w, h, refresh: [60] }, audio_channels: 2, keyboard: true, controllers: pads ? 4 : 0 };

  app = Screen.App(await coreExports(), { net: Native.net, ui: Ui, player, sound: Sound, storage: store }, caps, "Samsung TV");
  Keys.register();
  app.start(ip);

  // OK and Back held down (as on the other screen apps): at rest, holding OK makes this a meeting room's screen or
  // not; with several computers side by side, holding OK moves the remote's keys to the next; holding Back while a
  // computer shows brings this screen's panel. A short press does what it always does.
  // This screen's panel over the focused computer's picture (SCREENS.md): Back held, or Ctrl+Alt+Home on a keyboard.
  function openHere() {
    app.letGo();
    Ui.openHere({ get: () => app.here(), set: (later, inStep) => app.setHere(later, inStep), stop: () => app.endFocused() }, app.room());
  }

  const LONG_MS = 700;
  let held = null; // { code, long, timer }
  let swallow = 0; // the panel's last key: its let go is the panel's too
  const holdable = (code) => (code === 13 && (!app.showing() || app.tiles() > 1)) || (code === Keys.BACK && app.showing());
  function longPress(code) {
    if (!app.showing()) {
      if (code === 13) app.setRoom(!app.room());
    } else if (code === 13) app.focusNext();
    else if (code === Keys.BACK) openHere();
  }

  addEventListener("keydown", (e) => {
    Ui.wake();
    if (Ui.settingsOpen()) {
      const act = (what, value) => (what === "rename" ? app.rename(value) : what === "forget" ? app.forgetAll() : what === "room" ? app.setRoom(!app.room()) : 0);
      if (Ui.settingsKey(e.keyCode, act)) e.preventDefault();
      return;
    }
    if (held && held.code === e.keyCode) {
      e.preventDefault();
      return; // the remote repeats a key held down
    }
    if (Ui.hereOpen()) {
      Ui.hereKey(e.keyCode);
      swallow = e.keyCode;
      e.preventDefault();
      return;
    }
    if (app.showing() && e.code === "Home" && e.ctrlKey && e.altKey) {
      openHere();
      e.preventDefault();
      return;
    }
    if (holdable(e.keyCode)) {
      const h = { code: e.keyCode, long: false, timer: 0 };
      h.timer = setTimeout(() => { h.long = true; longPress(h.code); }, LONG_MS);
      held = h;
      e.preventDefault();
      return;
    }
    if (!app.showing()) {
      if (e.keyCode === 40) {
        let version = "";
        try { version = tizen.application.getAppInfo().version; } catch (_) {}
        Ui.openSettings({ paired: app.paired(), about: version ? [["Version", version]] : [] });
      }
      else if (e.keyCode === Keys.BACK) {
        app.goodbye();
        call(() => tizen.application.getCurrentApplication().exit());
      } else return;
      e.preventDefault();
      return;
    }
    const u = Keys.usage(e);
    if (u) {
      app.key(u, true, Keys.modifiers(e));
      e.preventDefault();
    }
  });
  addEventListener("keyup", (e) => {
    if (held && held.code === e.keyCode) {
      const h = held;
      held = null;
      clearTimeout(h.timer);
      e.preventDefault();
      if (h.long) return;
      // A short press: OK pairs at rest; while showing, the key goes to the computer after all.
      if (!app.showing()) {
        if (h.code === 13) app.pair();
        return;
      }
      const u = Keys.usage(e);
      if (u) {
        app.key(u, true, 0);
        app.key(u, false, 0);
      }
      return;
    }
    if (Ui.hereOpen() || swallow === e.keyCode) {
      if (swallow === e.keyCode) swallow = 0;
      e.preventDefault();
      return;
    }
    const u = Keys.usage(e);
    if (app.showing() && u) {
      app.key(u, false, Keys.modifiers(e));
      e.preventDefault();
    }
  });
  // Game controllers, polled each frame while a computer shows (the core sends what changed, and repairs losses).
  if (pads) {
    const poll = () => {
      if (app.showing()) {
        const list = navigator.getGamepads() || [];
        let n = 0;
        for (const g of list) {
          if (g && g.connected && n < 4) app.pad(Screen.padOf(g, n++));
        }
      }
      requestAnimationFrame(poll);
    };
    requestAnimationFrame(poll);
  }
  // Hidden (another app in front), the page's code stops: say goodbye on the network; back in front, announce again.
  document.addEventListener("visibilitychange", () => (document.hidden ? app.goodbye() : app.announce()));
  addEventListener("unload", () => app.goodbye());

  async function coreExports() {
    let instance;
    const env = { odp_random: (p, n) => crypto.getRandomValues(new Uint8Array(instance.exports.memory.buffer, p, n)) };
    // XMLHttpRequest reads the app's own files on every TV (fetch of a packaged file isn't on all of them).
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
