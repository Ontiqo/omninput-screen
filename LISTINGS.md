# Store listings: Omninput Screen

Drafts for Ben's sign-off (stocktake C8). One text for every store, cut to each store's limits below. The app is
free; it shows a computer's screen that Omninput sends to it. Copy rules: say what it does; no reassurance (safe,
secure, private, "nothing is sent", "no subscription"); no other editions or prices; "Omninput" is the product name,
used as ours.

## The text

**Name:** Omninput Screen

**Short line (80):** Show your computer's screen on this TV, with sound, and use the remote on it.

**Description:**

Omninput Screen turns this TV, tablet or console into a screen for your computers. With Omninput on your Windows, Mac
or Linux computer, choose this screen under Screens and type the PIN it shows: your computer's screen appears here,
with its sound.

- Mirror your screen, extend it (a second display), or show one window.
- Several computers side by side, each in its own part of the screen.
- The remote's arrows, OK and Back go to the computer; so does a keyboard, and game controllers connected to this
  device play on the computer as controllers.
- Sound plays here in step with the picture, and with every other screen playing the same computer.
- Meeting room: the PIN stays on screen, anyone in the room can show their screen, and each guest is forgotten when
  they leave. The room's own computers can see who is showing and end it.
- Hardware decoding: H.264 everywhere, and HEVC or AV1 where this device decodes them.

Start on the computer: open Omninput, then Screens. Get Omninput at omninput.app.

**What's new (first release):** First release.

**Keywords (Apple, 100):** screen,mirror,cast,display,extend,second screen,remote,TV,meeting room,presentation

## Per store

| Store | Fields and limits | Notes |
|---|---|---|
| Google Play (phones, tablets, Google TV, Android TV) | Title 30, short description 80, full description 4000 | Category Tools. TV needs the banner and TV screenshots (1920x1080); phone and tablet shots are in `android/listing/`. Data safety: no data collected by us; the app talks to computers on the local network |
| Amazon Appstore (Fire TV, Fire tablets) | Title, short description 1200, long description 4000, feature bullets (up to 5) | Use the first five bullets above as the feature bullets |
| Apple App Store (Apple TV, iPad, iPhone, Mac) | Name 30, subtitle 30 ("Show your computer on this TV"), promotional text 170, description 4000, keywords 100 | Promotional text: "Show your Windows, Mac or Linux computer here, with sound, and use the remote on it. Several computers side by side; meeting rooms." Local network permission text in the app's Info.plist already says what it is for |
| Microsoft Store (Xbox, Windows) | Description 10000, short description 1000 (Xbox), product features (up to 20, 200 each) | Xbox adds: "On a monitor shared with a computer, switch the monitor to another input from the console's menu." Features: the bullets above |
| Samsung Seller Office (Tizen TVs, 2021 on) | App name, description 4000, keywords | Category Lifestyle or Utility; "Samsung TVs from 2021 (Tizen 6.0 and later)" in the description's last line. Add: "Films from streaming services that protect their video show as a black area on this TV; everything else on the screen shows." |
| LG Seller Lounge, VIDAA | App name, description, keywords | Same text, plus the Samsung line about protected films. VIDAA adds: "If your computer isn't listed, add it by its address in this app's settings." |

## Screenshots still to make

- TV (1920x1080): resting screen with PIN; a computer showing; two side by side; the settings. Chromecast (adb
  screencap) and the Xbox (Device Portal) can supply them; Apple TV from its simulator once it runs (AWS M4 Mac).
- Samsung: from the browser preview (`tizen/test/preview.html`) until a TV is back.
