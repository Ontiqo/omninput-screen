# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""The UX scenario LG's QA asks for with a submission (webtv/qa/ux-scenario.pdf): what each screen is, which keys do
what, and how to test with a computer. Pictures from the Play listing (android/listing/tv-*.png), which are the same
screens as on webOS.

    python tools/make-lg-ux-scenario.py
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, JpegImagePlugin  # noqa: F401 (the PDF writer needs JPEG registered)

ROOT = Path(__file__).resolve().parent.parent
PICS = ROOT / "android" / "listing"
OUT = ROOT / "webtv" / "qa" / "ux-scenario.pdf"
W, H = 1754, 1240  # A4 landscape at 150 dpi
FONT = "C:/Windows/Fonts/segoeui.ttf"
BOLD = "C:/Windows/Fonts/segoeuib.ttf"

PAGES = [
    (None, "Omninput Screen for LG TVs: UX scenario", [
        "Omninput Screen shows the computers on the TV's local network that run Omninput (Windows, macOS, Linux).",
        "The TV shows a computer's screen and plays its sound; the remote works that computer.",
        "",
        "No log-in, no account, no in-app purchase, no advertising. Category: Life > Utility. Rating: General Audiences.",
        "",
        "To test with a computer (same network as the TV):",
        "1. On a Windows, Mac or Linux computer, install Omninput from omninput.app/download (14-day trial).",
        "2. In Omninput, open Screens. The TV is listed by its name. Choose it.",
        "3. On the TV, press OK for a PIN and type it on the computer. The computer's screen then shows on the TV.",
        "4. On the computer, stop showing on the TV: the TV returns to its resting screen.",
        "",
        "Without a computer, the resting screen, the PIN and the settings can be checked (pages 2-4).",
        "",
        "Magic Remote: the pointer works everywhere. At rest a click shows a PIN and a click on the bottom line opens the",
        "settings; in the settings it points at and clicks a line, and the wheel moves through them. While a computer",
        "shows, the pointer is that computer's mouse (click, wheel); with two, a click on the other one moves to it.",
    ]),
    ("tv-1-resting.png", "1. Resting screen (when the app opens)", [
        "Shows this TV's name, two steps for the computer, and the TV's network address.",
        "OK: shows a PIN (page 3).   Down: this screen's settings (page 4).",
        "Hold OK: makes this a meeting room's screen (hold again to undo).   Back: leaves the app.",
    ]),
    ("tv-2-pin.png", "2. PIN", [
        "After OK on the resting screen. The six-digit PIN is typed on the computer to pair it with this TV, once.",
        "A new PIN each time OK is pressed. Down: settings. Back: leaves the app.",
    ]),
    ("tv-3-settings.png", "3. This screen's settings", [
        "Down on the resting screen. Up/Down move, OK chooses, Back closes.",
        "Rename this screen: the name computers list it by (on-screen keyboard).",
        "Make this a meeting room's screen: for a room where several people show their computers.",
        "Forget the computers paired here: appears once one is paired; asks first.   About this screen: name, version.",
        "Close: back to the resting screen.",
    ]),
    ("tv-4-computer.png", "4. A computer showing on the TV", [
        "The computer's screen fills the TV, with its sound. The remote's keys go to that computer: arrows, OK (Enter),",
        "Back (Escape), Play/Pause (Space). The picture leaves when the computer stops showing.",
    ]),
    ("tv-5-side-by-side.png", "5. Two computers side by side", [
        "Two computers can show at once. The remote works the one that is framed; hold OK to move the keys and sound",
        "to the other. Hold Back for this screen's sound and to stop showing the framed one. When both stop, the resting screen returns.",
    ]),
]


def page(pic, title, lines):
    im = Image.new("RGB", (W, H), "white")
    d = ImageDraw.Draw(im)
    d.text((80, 60), title, font=ImageFont.truetype(BOLD, 46), fill=(10, 16, 22))
    body = ImageFont.truetype(FONT, 28)
    y = 140
    if pic:
        p = Image.open(PICS / pic).convert("RGB")
        p.thumbnail((W - 160, 760))
        im.paste(p, (80, y))
        d.rectangle((80, y, 80 + p.width, y + p.height), outline=(200, 200, 200))
        y += p.height + 40
    for line in lines:
        d.text((80, y), line, font=body, fill=(30, 30, 30))
        y += 44
    return im


def main():
    OUT.parent.mkdir(parents=True, exist_ok=True)
    pages = [page(*p) for p in PAGES]
    pages[0].save(OUT, save_all=True, append_images=pages[1:], resolution=150)
    print(OUT)


if __name__ == "__main__":
    main()
