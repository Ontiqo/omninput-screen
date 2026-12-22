# One resting screen and one settings panel on every screen

Every screen Omninput shows on looks and works the same at rest: the TV apps (Android TV and Google TV, Apple TV,
Samsung, LG, Titan, VIZIO, Vega), the Xbox app, and the kiosk images (PC, Pi), whose resting screen the engine draws
(Omninput's `omninput-cast idle` and `kiosk_menu.rs`). Each platform adds only the settings it alone has. Samsung's
app (tizen/app) is the reference drawing: `tizen/test/preview.html?pin=123456&settings` shows it in a browser.

## The resting screen

Laid out for 1280 x 720 and scaled to the screen (taller screens keep the layout from the top).

| Part | Where | What |
|---|---|---|
| Mark | 72, 56, 40 square | Omninput's tile, then **Omninput** (26 px, bold) |
| Clock | right edge less 72, 60 | HH:MM, 26 px, muted |
| Lead | 72, 196 | "This screen is" (22 px, muted); "Meeting room" on a meeting room's screen |
| Name | 72, 226 | the screen's name, 84 px bold, smaller until it fits 1136 px |
| Card 1 | 72, 420, 320 x 220 | **1**, then "On your computer, open **Omninput**, then **Screens**." (20 px) |
| Card 2 | 408, 420, 320 x 220 | **2**, then "Choose **name**. Press **OK** here if it asks for a PIN."; after OK: "Type this PIN on the computer:" and the PIN (56 px, bold, green, in two threes) |
| Get | 908, 420, 300 x 110 | "No Omninput yet?" and omninput.app/get (link colour), 19 px |
| Footer | 72, bottom less 44 | "Not listed? Add it by address: **address:port** · Press **▼** for this screen's settings" (18 px, muted) |

- A kiosk (PC or Pi) shows the PIN without OK, as "Choose **name**, then type this PIN:": it may have no keyboard or
  remote at all.
- Touch screens say "Touch and hold for this screen's settings"; a Mac, "Click and hold here for this screen's settings".
- Colours: background night #0A1016 with a green glow top left and a blue one bottom right; ink #E9F1F5, muted
  #A3B3BD, green #2EE0A4, link #6CC9EA, cards #121C25 at 82% with a #22303B line, 18 px corners.
- Against burn-in, everything over the background moves a little every five minutes and dims after ten idle minutes.

## The panel over a picture

While a computer shows, the same panel sits at the top of the screen over the picture, which it leaves as it is. It is
about the computer the remote controls. It goes with Back, when that computer stops, or by itself after 20 s.

- **Opening it:** hold **Back**, or press Menu or Settings where the remote has one. On an Apple TV hold **Play/Pause**
  (tvOS itself takes a held Menu to the Home Screen); on Fire TV with Vega press **Menu** (Back reaches the app only once
  it is let go); on an Xbox controller hold **View and Menu** together (B is held in
  games, and goes straight to the computer). On a tablet or phone, hold a finger at the middle of the top edge, or a
  mouse's button there; on a keyboard, Ctrl+Alt+Home (a Mac's: Control-Option-Home). A press of Back still goes to the
  computer. Keys held when it opens are let go there, and the press that closes it is not the computer's.
- In a meeting room it opens on **Stop showing**, so holding Back and pressing OK sends the presenter away.
- A hint says so for 5 s when a computer starts to show: "Hold Back for this screen's sound and stop".
- Title "This screen"; the lines, in this order:
  1. **◀ Sound timing: normal ▶** ("35 ms later", "20 ms earlier"): Left and Right move it 5 ms, held they go on; OK
     puts it back to normal. 200 ms later at most, and no earlier than the sound has come.
  2. **In step with other screens: on / off**, only when other screens show the same.
  3. **Stop showing *computer***.
  4. **Close**.
- Under them: "◀ ▶ change · OK chooses · Back closes".
- The receiver (odp) keeps what is chosen for each computer, applies it, and tells the computer (`sync.trim`).

## The settings panel

Down (or Menu, or the platform's settings button) at rest opens it; a computer starting to show closes it.

- A panel 560 px wide, centred, over the resting screen darkened to 40%: #121C25, a #22303B line, 18 px corners,
  28 px inside. Title 30 px bold. Lines 24 px, 14 x 18 px inside, 12 px corners, 8 px apart; the chosen line has a
  2 px green outline and green at 12% behind it. Under the lines, 18 px muted: "OK chooses · Back closes" ("Back goes
  back" on a page of its own). A confirmation starts on Cancel.
  The hint names the platform's own buttons: "A chooses · B closes" on Xbox, "Select chooses · Menu closes" on
  Apple TV, "Tap a line · tap outside to close" on a tablet or phone, "Click a line · Esc closes" on a Mac.
- Up and Down move (and wrap), OK chooses, Back closes (or goes back a page).
- On a phone or tablet the panel never shrinks below three quarters of these sizes (18-point lines, 45 points apart,
  so a finger can hit them) and is as wide as a narrow phone allows; a name is typed at the top, clear of the keyboard.
  Where its longest line doesn't fit, all the lines get smaller together (to 0.8 at the least).
- The resting screen's parts never run over each other: on a short or narrow screen the gaps close up first, then
  everything gets smaller together until it fits, clear of the notch or Dynamic Island on either side.

The lines, in this order:

1. **Rename this screen…**: a page "Rename this screen" with the name in a text field (the platform's keyboard, or a
   keyboard plugged in, or letters chosen with the arrows where there is neither); "Press OK to keep the name, Back to
   leave it."
2. **Make this a meeting room's screen** / **Stop being a meeting room's screen**.
3. The platform's own lines:
   - kiosks: **Network: …** (cable, Wi-Fi "name", not connected; its page lists Wi-Fi networks), and **Video
     players: …** while they are missing or being fetched;
   - Android: **Kiosk mode: on / off**;
   - Xbox: **Switch to *input*** for each of the monitor's named inputs;
   - LG: **Add a computer by its address…**.
4. **Forget the computers paired here…** (only once one is): a page "Forget the *n* computers paired here?" (or
   "Forget *name*?"), "To show here again, each needs the PIN this screen shows.", lines **Forget** and **Cancel**.
5. **About this screen**: a page with the name, the address and port, the app's version, and on kiosks the network
   and the video players; Back returns.
6. **Close**.
