# Google Play listing: Omninput Screen (app.omninput.screen)

One listing covers Google TV, Android TV, phones and tablets. The images are in this folder: `tv-*.png` (1920x1080),
`tv-banner-1280x720.png` (the Android TV banner), `phone-*.png` and `tablet-*.png`, `icon-512.png` and
`feature-1024x500.png` (made in ontiqo-company `house/store/play-feature/omninput-screen`). `py tools/play.py listing`
puts the text and images on Play.

## Store listing (English, en-AU; the same text for en-US and en-GB)

**App name** (30 characters at most): Omninput Screen

**Short description** (80 at most, 70 used):
Show your computer's screen on this TV, and work it with the TV's remote.

**Full description** (4,000 at most):

Omninput Screen turns this TV into a screen for the computers on your network that run Omninput.

On your computer, open Omninput, then Screens, and choose this TV. The first time, type the PIN the TV shows. Your
computer's screen then shows here, with its sound, and the remote's arrows and OK work it.

- Mirror your screen, extend your desktop onto the TV, or show one window.
- Two to four computers side by side, each in its own part of the screen. Hold OK to move the remote to the next one.
- A meeting room's screen: its code always shows, anyone in the room shows their screen with it, and the TV forgets
  them when they stop.
- Films and shows play in their own streaming app while the computers keep time with them.
- Game controllers paired with the TV work the computer on screen.
- Several screens in one room play in step, with one playing the sound.

The picture and sound go straight from your computers to the TV over your local network.

Omninput runs on Windows, macOS and Linux. Get it at omninput.app.

**Category**: Tools. **Tags**: Remote desktop, Screen mirroring (as Play offers them).

**Contact**: the developer account's email and website https://omninput.app; privacy policy
https://omninput.app/privacy (section 10 covers the screen apps).

## App content answers

- **Privacy policy**: https://omninput.app/privacy
- **Ads**: no ads.
- **App access**: everything works without an account or a login. To see a computer's screen, a reviewer needs a
  computer with Omninput on the same network; the resting screen, the PIN and the settings work without one.
- **Content rating** (IARC questionnaire): category "All other app types"; no violence, sexuality, language, controlled
  substances or gambling; users don't interact or share content with other users through the app (it shows the
  user's own computers); no location sharing; no digital purchases. Expected: Everyone / PEGI 3.
- **Target audience**: 18 and over (a tool for computers; not made for children).
- **News app**: no. **Government app**: no. **Financial features**: none. **Health**: none.
- **Data safety**: no data collected and no data shared. The app exchanges the picture, sound and keys only with the
  user's own computers on the local network; Play's form counts transfers to a developer or third party, and there
  are none. No account, no analytics, no crash reporting.
- **Sensitive permissions**:
  - Notification access (`BIND_NOTIFICATION_LISTENER_SERVICE`, `.MediaAccess`): Android grants following another app's
    media session only with it. Cinema reads and controls the streaming app's playback so the computers keep time with
    it; no notification is read. The user turns it on only when Cinema asks for it.
  - Display over other apps (`SYSTEM_ALERT_WINDOW`): brings the app back in front when a cast starts or a Cinema title
    closes while another app is showing.
  - Device administrator (`.Kiosk$Admin`): kiosk mode only, turned on by the user in the app's settings, so the
    device shows only this app.
- **Android TV**: leanback launcher entry, the banner, D-pad navigation throughout; no touchscreen required.

## Release

- Signed with the upload key in `signing.properties` (the key file's location only; never commit the key).
- `./gradlew bundleRelease` → `app/build/outputs/bundle/release/app-release.aab`; first to the internal testing
  track, then production for TV, phone and tablet.
