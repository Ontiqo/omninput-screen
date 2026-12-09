// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
// Cinema's browser on a PC kiosk (kiosk/README.md, "Protected films"): castLabs Electron for Content Security, which
// installs Google's Widevine CDM through the component updater the first time it runs. It takes the same arguments
// the engine gives Chrome or Chromium (engine/cinema.rs): --user-data-dir=, --app=<url> (or --headless=new <url>),
// and the engine steers the page over the DevTools port, whose number goes to DevToolsActivePort in the profile.
// `--check-widevine` prints the CDM's status and whether the page can use it, then quits (kiosk checks).
const { app, BrowserWindow, components } = require('electron');

const args = process.argv.slice(1);
const option = (name) => {
  const a = args.find((x) => x.startsWith(`--${name}=`));
  return a ? a.slice(name.length + 3) : null;
};
const profile = option('user-data-dir');
if (profile) app.setPath('userData', profile);
const headless = args.includes('--headless=new');
const check = args.includes('--check-widevine');
const url = option('app') || args.find((a) => /^(https?|file):\/\//.test(a)) || 'about:blank';

app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required');
if (!app.commandLine.hasSwitch('remote-debugging-port')) app.commandLine.appendSwitch('remote-debugging-port', '0');
// Streaming services read the browser's name: as Chrome's, without Electron's and this app's tokens.
app.userAgentFallback = app.userAgentFallback.replace(/ Electron\/\S+/, '').replace(/ omninput-cinema\/\S+/, '');

app.whenReady().then(async () => {
  try {
    await components.whenReady();
  } catch (e) {
    console.error(`Widevine isn't ready: ${e}`);
  }
  if (check) {
    console.log(JSON.stringify(components.status()));
    try {
      // A page in a secure context (a local file is one): protected media is only offered to those.
      const page = require('path').join(require('os').tmpdir(), `omninput-cinema-check-${process.pid}.html`);
      require('fs').writeFileSync(page, '<!doctype html><title>check</title>');
      const w = new BrowserWindow({ show: false });
      await w.loadFile(page);
      console.log(await w.webContents.executeJavaScript(
        `navigator.requestMediaKeySystemAccess('com.widevine.alpha', [{initDataTypes: ['cenc'],
          videoCapabilities: [{contentType: 'video/mp4; codecs="avc1.42E01E"'}]}])
          .then((a) => 'widevine: usable (' + a.keySystem + ')', (e) => 'widevine: ' + e.message)`
      ));
      require('fs').rmSync(page, { force: true });
    } catch (e) {
      console.log(`widevine: the check failed: ${e}`);
    }
    app.quit();
    return;
  }
  const win = new BrowserWindow({
    show: !headless,
    fullscreen: !headless,
    kiosk: !headless,
    autoHideMenuBar: true,
    backgroundColor: '#000000',
    webPreferences: { contextIsolation: true, sandbox: true },
  });
  win.loadURL(url);
});

app.on('window-all-closed', () => app.quit());
