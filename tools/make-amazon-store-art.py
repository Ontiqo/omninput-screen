# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Draws the Amazon Appstore Fire TV art (amazon/), in the Xbox art's style: the background image (1920 x 1080, no
text: Fire TV lays the app's details over it), the featured content background (1920 x 720, no text) and the
featured content logo (640 x 260, the icon and the name on a transparent ground).

python tools/make-amazon-store-art.py   (after tools/make-icons.py)
"""
import importlib.util
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("xbox_art", HERE / "make-xbox-store-art.py")
xbox = importlib.util.module_from_spec(spec)
spec.loader.exec_module(xbox)


def logo(w: int, h: int) -> Image.Image:
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    s = int(h * 0.72)
    icon = Image.open(xbox.ICON).convert("RGBA").resize((s, s), Image.LANCZOS)
    bold = ImageFont.truetype(str(xbox.FONTS / "segoeuib.ttf"), int(h * 0.26))
    light = ImageFont.truetype(str(xbox.FONTS / "segoeui.ttf"), int(h * 0.17))
    d = ImageDraw.Draw(img)
    nb, sb = d.textbbox((0, 0), "Omninput", font=bold), d.textbbox((0, 0), "Screen", font=light)
    gap = int(h * 0.1)
    total = s + gap + max(nb[2] - nb[0], sb[2] - sb[0])
    x = (w - total) // 2
    img.alpha_composite(icon, (x, (h - s) // 2))
    tx = x + s + gap
    th = (nb[3] - nb[1]) + int(h * 0.06) + (sb[3] - sb[1])
    ty = (h - th) // 2
    d.text((tx - nb[0], ty - nb[1]), "Omninput", font=bold, fill=xbox.INK)
    d.text((tx - sb[0], ty + (nb[3] - nb[1]) + int(h * 0.06) - sb[1]), "Screen", font=light, fill=xbox.MUTED)
    return img


def main() -> None:
    out = xbox.ROOT / "amazon"
    out.mkdir(parents=True, exist_ok=True)
    for name, img in {
        "firetv-background-1920x1080.png": xbox.hero(1920, 1080),
        "firetv-featured-background-1920x720.png": xbox.hero(1920, 720),
        "firetv-featured-logo-640x260.png": logo(640, 260),
    }.items():
        img.save(out / name, optimize=True)
        print(out / name)


if __name__ == "__main__":
    main()
