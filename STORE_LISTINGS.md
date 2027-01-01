# Store listings for the Omninput Screen apps

Text for each store, ready to paste; Google Play's is in `android/listing/LISTING.md`, with its app content answers.
Privacy policy for every store: https://omninput.app/privacy (section 10 covers the screen apps). Support and
marketing address: https://omninput.app. No account, no ads, no in-app purchases, no data collected, in every store.

The same words run through each: say what the app does and where to start; the screen shows the steps.

## Apple App Store (one app: Apple TV, iPhone and iPad, Mac; universal purchase)

**Name** (30): Omninput Screen

**Subtitle** (30, 27 used): Your computer, on this screen

**Promotional text** (170, 121 used):
Show your computer's screen here: mirror it, extend your desktop, or show one window. Several computers side by side.

**Description** (4,000):

Omninput Screen turns this Apple TV, iPad, iPhone or Mac into a screen for the computers on your network that run
Omninput.

On your computer, open Omninput, then Screens, and choose this screen. The first time, enter the PIN it shows. Your
computer's screen then shows here, with its sound.

- Mirror your screen, extend your desktop onto this one, or show one window.
- Two to four computers side by side, each in its own part of the screen.
- On Apple TV, the Siri Remote's touch surface and buttons work the computer on screen; game controllers paired with
  the Apple TV work it as a controller.
- On iPad and iPhone, your fingers and Apple Pencil work the computer on screen.
- A meeting room's screen: its code always shows, anyone in the room shows their screen with it, and the screen
  forgets them when they stop.
- Several screens in one room play in step, with one playing the sound.

The picture and sound go straight from your computers to this screen over your local network.

Omninput runs on Windows, macOS and Linux. Get it at omninput.app.

**Keywords** (100, 94 used): screen mirroring,cast,second screen,extend display,presentation,meeting room,TV,remote desktop

**Category**: Utilities (secondary: Productivity). **Age rating**: 4+ (no objectionable content; questionnaire all
"None"). **Price**: free.

**App Privacy**: Data Not Collected.

**App Review notes**:
Each platform has its own (set 2026-12-19, read them in App Store Connect): purpose and audience, how to try it with a
computer (Omninput from omninput.app/download, everything works for 14 days), no accounts, user content or purchases, no
external services, the same in every region, nothing regulated. The Mac's start with why it accepts incoming
connections (com.apple.security.network.server), repeated under App Sandbox Information.

**Local network usage description** (Info.plist, already in the app): says it finds and receives from computers on
this network.

**Submission 1** (2026-12-19): app 6840156058, version 1.0 on each platform: tvOS and iOS build 5, macOS (Mac Catalyst)
build 6 (it names itself by the Mac's host name). Five screenshots per device from `tools/make-apple-store-shots.py`
(Apple TV, 13-inch iPad, 6.9-inch iPhone, Mac). China's Security Assessment and AI Generated Content forms answered No;
tvOS privacy policy text set. All three waiting for review.

**Review, 2026-12-19:** Apple asked for more before reviewing two of them; neither message named a fault in the app.
- **macOS**: an automated check asked what `com.apple.security.network.server` is for. Answered (the app listens for
  computers), put in the notes and App Sandbox Information, and resubmitted with build 6 unchanged.
- **iOS**: guideline 2.1 for a new app: a recording on a physical device and seven questions. The recording was made on
  a rented iPhone 18 Pro, iOS 27 (AWS Device Farm); it showed the settings panel too small to read or tap on a phone,
  fixed in build 7. Taking new screenshots then showed the resting screen's cards running over its footer on a short
  phone (a closed iPhone Duo) and, on its side, over each other; fixed in build 9, checked in the simulator. Answered and resubmitted
  with build 9 the same day; the notes say the recording is of build 7.

**tvOS review, 2026-12-24:** rejected for information (guideline 2.1), no fault in the app named; build 5 reviewed on an
Apple TV. The Mac and iOS versions are still waiting for review. Not answered yet. Apple wants:
- A **filmed** demo video (not a simulator) with a physical Apple TV and the Mac both in view: first pairing, then the
  whole workflow. Its link goes in App Review Information, then reply in the submission.
- The business model (2.1(b)): who uses paid content, where it is bought, what purchases the app gives access to, and
  what is unlocked without In-App Purchase.

**Pictures added 2026-12-19:** iPhone Duo screenshots (1398 x 2034, the closed size: the app's own drawing, as
`simctl io screenshot` fails on the Duo) and the product page header and search results image from
`tools/make-apple-creative-assets.py` (no words, logos or prices, the subject inside Apple's art safe area).

## Microsoft Store: Xbox (9NKZCDGHGR26)

The listing is for Xbox only (Windows uses the full Omninput app).

**Submission 1** (2026-12-18): package OmninputScreen-1.0.22.0-x64-store.msix (Windows.Xbox only, future device families off), free in all markets, Utilities + tools, privacy https://omninput.app/privacy, IARC 3+ / Everyone (all answers No, as on Google Play). Art in `xbox/store/`: three 1920 x 1080 screenshots (the first a real Xbox capture through the Device Portal), poster, box art, super hero art (no text), titled hero art, branded key art (title in the top 3/4), featured promotional square art (no text) and the 300/150/71 tiles, all from `tools/make-xbox-store-art.py`. Short and voice title Omninput Screen; keywords: screen mirroring, cast PC to TV, second screen, extend display, screen sharing, meeting room display, Mac and Linux on TV. Notes for certification say how to pair it with a computer running Omninput. Submitted for certification 2026-12-19.

**Product name**: Omninput Screen

**Short description** (1,000; shown on Xbox):
Show your computer's screen on your TV through this Xbox, and work it with the controller.

**Description** (10,000):

Omninput Screen turns this Xbox into a screen for the computers on your network that run Omninput.

On your computer, open Omninput, then Screens, and choose this Xbox. The first time, press A for a PIN and type it on
the computer. Your computer's screen then shows on the TV, with its sound.

- Mirror your screen, extend your desktop onto the TV, or show one window, in up to 4K where the console decodes it.
- Two to four computers side by side, each in its own part of the screen.
- The controller works the computer on screen, as keys or as a controller to a computer that takes one. A keyboard,
  mouse or media remote plugged into the Xbox works it too.
- A meeting room's screen: its code always shows, anyone in the room shows their screen with it, and the Xbox
  forgets them when they stop.
- Switch your monitor from a computer to the Xbox and back, where the monitor allows it.

The picture and sound go straight from your computers to the Xbox over your local network.

Omninput runs on Windows, macOS and Linux. Get it at omninput.app.

**Features** (up to 20, 200 characters each):
- Show a computer's screen on your TV through the Xbox
- Mirror, extend or show one window
- Up to four computers side by side
- The controller, a keyboard or a mouse works the computer on screen
- Meeting room screens with a code that always shows

**Category**: Utilities & tools. **Age rating** (IARC): no interactive elements beyond the user's own computers; 3+.
**Pricing**: free. **Device family**: Xbox.

## Amazon Appstore: Fire TV (the Android app; Fire OS 6 and later)

**Title**: Omninput Screen

**Short description** (1,200):
Show your computer's screen on this TV through the Fire TV, and work it with the Fire TV remote. On your computer,
open Omninput, then Screens, and choose this Fire TV. Mirror your screen, extend your desktop, or show one window; two
to four computers side by side.

**Long description** (4,000): the Google Play full description, with "Fire TV" for "TV" in its first paragraph and
without the Cinema line (it needs Android's notification access, which Fire OS keeps for its own apps).

**Product feature bullets**:
- Show a computer's screen on your TV
- Mirror, extend or show one window
- Up to four computers side by side
- The remote works the computer on screen
- Meeting room screens with a code that always shows

**Category**: Utility. **Content rating**: All ages (no content in the questionnaire). **Price**: free.
**Device support**: Fire TV (2nd generation and later, Fire OS 6+; Fire TV Stick 1st generation on Fire OS 5 is
excluded by minSdk 24).

**Submission 1** (2026-12-19): app `amzn1.devportal.mobileapp.af4d7a9f175c4452851a62fd31c09baa`, SKU
app.omninput.screen; the Play bundle `OmninputScreen-1.0.0-100.aab` (version code 100), no Amazon DRM; Utilities ›
Remote PC Access; English; free in every country; target audience 18+; content questionnaire all None/No; no user
data collected; privacy https://omninput.app/privacy. Art: icons 512 and 114, tablet screenshots (tablet 1–3 and tv-4,
tv-5), the 1024x500 promo, Fire TV icon (the TV banner), five Fire TV screenshots, and `amazon/` from
`tools/make-amazon-store-art.py` (background 1920x1080, featured logo 640x260, featured background 1920x720). Devices:
Amazon's preselection (12 Fire tablets, 97 Fire TVs, 2 rear-seat car screens); touch yes, offline no; testing
instructions as Samsung's QA note. Submitted for review at 100% rollout. Vega OS is not in this release: its package
has no app icon yet and hasn't run on a stick (vega/README.md); it goes in as its own release on this listing.
Vega 1.0.0 (build 1) built 2026-12-19 with its icon (`vega/build.sh release` on a testbench Ubuntu VM; armv7, aarch64
and x86_64 `.vpkg`s kept outside git in `vega/dist/`). While the Fire OS release is in review the listing offers only
"Cancel Release", so the Vega release (armv7, Amazon Vega TV) waits until that review ends.

**Live** (2026-12-23): 1.0.0 (version code 100) passed review and is published: https://www.amazon.com/dp/B0HWRNN9ZG
(ASIN B0HWRNN9ZG). The listing takes a new release again. Don't send the Vega package of 2026-12-19: it lacks the Menu
and held-OK corrections and the panel over a picture (branch `receiver-panel`) and the smoother sound (b5d1df1). Build a
new one for both Fire OS and Vega once the sound has been listened to.

## Samsung Seller Office: Samsung TVs (Tizen, 2021 and later)

**App title**: Omninput Screen

**Description** (4,000):

Omninput Screen turns this Samsung TV into a screen for the computers on your network that run Omninput.

On your computer, open Omninput, then Screens, and choose this TV. The first time, press OK on the remote for a PIN
and type it on the computer. Your computer's screen then shows here, with its sound, and the remote's arrows and OK
work it.

- Mirror your screen, extend your desktop onto the TV, or show one window.
- Two or more computers side by side, where the TV plays more than one picture at a time; otherwise the computers
  combine their pictures into one for it.
- A meeting room's screen: its code always shows, anyone in the room shows their screen with it, and the TV forgets
  them when they stop.

The picture and sound go straight from your computers to the TV over your local network.

Omninput runs on Windows, macOS and Linux. Get it at omninput.app.

**Category**: Lifestyle (Samsung has no Utilities category for TV apps). **Age rating**: All. **Price**: free.
**Test information for QA**: the app needs a computer with Omninput on the same network to show a picture; without
one, the resting screen, the PIN (OK) and the settings (Down) can be checked.

**Submission 1** (2026-12-19): app 3202612052243, version 1.0.2 (`tizen/build.sh`, profile `omninput`), released to
all 100 model groups of 2022 to 2026 (licensed LIC/LIC2 models included), optional update, minor defects allowed,
app source not shared. The tester note says how to pair it with Omninput and what to check without a computer. Status:
Submitted.

## Titan OS Partner Portal (Philips, JVC and other Titan OS TVs; the hosted page)

**Submission 1** (2026-12-19): app 1563, Omninput Screen, Lifestyle, global, English; URL http://titan.omninput.tv/
(plain http on purpose: titan/README.md). Developer site https://ontiqo.com, documentation https://omninput.app/screens.
1080p, no login, no IP blocking, no cookies, no ads, video and audio. Submitted to Titan's QA.

**QA report, 2026-12-23:** failed on all 21 TVs (Philips 2023 to 2026, JVC, Sharp): blank screen. A redirect loop at the
address, not the app; fixed 2026-12-24 (titan/README.md, "The redirect loop"). The app itself is unchanged. The
issue was marked fixed in the portal the same day, with a comment asking them to test again.

**QA report, 2027-01-01:** the app opens, but on all 21 TVs "Try it without a computer" stopped answering the remote: the
picture had stopped (the TV's player refuses small changes of speed and is slow to jump). Fixed in odp's `web/page/mse.js`
(f93d848) and live the same day, with `sound.js` left as it was. Both issues marked fixed, with comments. Waiting for
their retest; not yet seen on a Titan OS TV.

**Titan's question, 2026-12-31:** the testers may not install Omninput on their PCs, and took it for a subscription; the
finding was open again. Answered 2027-01-01: "Try it without a computer" is in the live app (titan/README.md), and the
price was explained. Marked fixed again (still Fixed after a reload); waiting for the retest.

**User agent change, 2027 TVs** (Titan's email, 2026-12-24): `CE-HTML`, `SignOn` and `WhaleTV` leave the string. The app
reads only the brand in brackets; `platform.js` gives "Philips TV" for both of Titan's examples. Nothing to do.

## LG Seller Lounge (LG webOS TVs, 2021 and later)

**Submission 1** (2026-12-19): app ID app.omninput.screen, Life > Utility, General Audiences (Brazil self-check: All),
all countries, English plus Russian (LG asks for Russian text where it serves Russia). Two packages from
`webtv/build.sh`: 1920x1080 (UHD models) and 1280x720 (Full HD models, `build/720`), SDK 6.0.0, 2021 and later.
Icons from `tools/make-lg-icons.py` (solid background), tile colour #0A1016, screenshots tv-4, tv-5, tv-1, tv-2, tv-3.
Magic Remote and general remote; no billing, no ads, no geo block; player: H.264, PCM, own protocol over WebSocket.
UX scenario `webtv/qa/ux-scenario.pdf` (`tools/make-lg-ux-scenario.py`), self-check list Pass / N/A. Submitted to
LG's QA (status: App Packaging Request).
