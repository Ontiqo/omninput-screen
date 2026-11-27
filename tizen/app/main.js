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
  const appRef = { delay: (us) => app && app.delay(us), decoderFailed: () => app && app.decoderFailed() };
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
  const caps = { decode, display: { w, h, refresh: [60] }, audio_channels: 2, keyboard: true };

  app = Screen.App(await coreExports(), { net: Native.net, ui: Ui, player, sound: Sound, storage: store }, caps, "Samsung TV");
  Keys.register();
  app.start(ip);

  addEventListener("keydown", (e) => {
    Ui.wake();
    if (Ui.settingsOpen()) {
      if (Ui.settingsKey(e.keyCode, (what, value) => (what === "rename" ? app.rename(value) : what === "forget" ? app.forgetAll() : 0))) e.preventDefault();
      return;
    }
    if (!app.showing()) {
      if (e.keyCode === 13) app.pair();
      else if (e.keyCode === 40) Ui.openSettings();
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
    const u = Keys.usage(e);
    if (app.showing() && u) {
      app.key(u, false, Keys.modifiers(e));
      e.preventDefault();
    }
  });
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
