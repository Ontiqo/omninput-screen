# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Draws the Xbox Store listing art (xbox/store/): the 9:16 poster art (1440 x 2160) the Store needs on Xbox and the
1:1 box art (2160 x 2160), in the style of the TV banner: the night background with its two glows, the Omninput
Screen icon, and the name.

python tools/make-xbox-store-art.py   (after tools/make-icons.py)
"""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

NIGHT = (10, 16, 22)
INK = (233, 241, 245)
MUTED = (163, 179, 189)
ROOT = Path(__file__).resolve().parent.parent
ICON = ROOT / "appletv/OmninputScreen/AssetsMac.xcassets/AppIcon.appiconset/icon-512@2x.png"
FONTS = Path("C:/Windows/Fonts")


def background(w: int, h: int) -> Image.Image:
    img = Image.new("RGBA", (w, h), NIGHT + (255,))
    glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    g = ImageDraw.Draw(glow)
    r0 = int(max(w, h) * 0.7)
    for r in range(r0, 0, -max(2, r0 // 120)):
        a = int(70 * (1 - r / r0) ** 2)
        g.ellipse((int(w * 0.18) - r, int(h * 0.2) - r, int(w * 0.18) + r, int(h * 0.2) + r), fill=(21, 201, 143, a))
        g.ellipse((int(w * 0.85) - r, int(h * 0.9) - r, int(w * 0.85) + r, int(h * 0.9) + r), fill=(59, 110, 240, a))
    return Image.alpha_composite(img, glow)


def art(w: int, h: int) -> Image.Image:
    """The icon above the name, centred; sizes follow the width so the poster and the box art match."""
    img = background(w, h)
    icon = Image.open(ICON).convert("RGBA")
    s = int(w * 0.42)
    bold = ImageFont.truetype(str(FONTS / "segoeuib.ttf"), int(w * 0.13))
    light = ImageFont.truetype(str(FONTS / "segoeui.ttf"), int(w * 0.085))
    d = ImageDraw.Draw(img)
    name_h = d.textbbox((0, 0), "Omninput", font=bold)
    sub_h = d.textbbox((0, 0), "Screen", font=light)
    gap1, gap2 = int(w * 0.07), int(w * 0.02)
    total = s + gap1 + (name_h[3] - name_h[1]) + gap2 + (sub_h[3] - sub_h[1])
    y = (h - total) // 2
    img.alpha_composite(icon.resize((s, s), Image.LANCZOS), ((w - s) // 2, y))
    y += s + gap1
    d.text(((w - (name_h[2] - name_h[0])) // 2 - name_h[0], y - name_h[1]), "Omninput", font=bold, fill=INK)
    y += (name_h[3] - name_h[1]) + gap2
    d.text(((w - (sub_h[2] - sub_h[0])) // 2 - sub_h[0], y - sub_h[1]), "Screen", font=light, fill=MUTED)
    return img.convert("RGB")


def main() -> None:
    out = ROOT / "xbox/store"
    out.mkdir(parents=True, exist_ok=True)
    for name, (w, h) in {"poster-1440x2160.png": (1440, 2160), "boxart-2160x2160.png": (2160, 2160)}.items():
        p = out / name
        art(w, h).save(p, optimize=True)
        print(p)


if __name__ == "__main__":
    main()
