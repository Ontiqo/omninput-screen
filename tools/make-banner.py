# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Draws the TV launcher banner (drawable-xhdpi/banner.png, 640 x 360: 320 x 180 dp) from the Omninput mark.

python tools/make-banner.py   (after tools/make-icons.py)
"""
import re
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

W, H = 640, 360
NIGHT = (10, 16, 22)
INK = (233, 241, 245)
MUTED = (163, 179, 189)


def mark(svg: str, size: int) -> Image.Image:
    """The mark as a white-on-transparent image `size` pixels square (its paths are M/L/Z only, even-odd filled)."""
    d = re.search(r' d="([^"]+)"', svg).group(1)
    scale = 4 * size / 24
    mask = Image.new("L", (size * 4, size * 4), 0)
    for sub in re.findall(r"M[^MZ]*Z?", d):
        pts = [(float(x) * scale, float(y) * scale) for x, y in re.findall(r"(-?[\d.]+),(-?[\d.]+)", sub)]
        one = Image.new("L", mask.size, 0)
        ImageDraw.Draw(one).polygon(pts, fill=255)
        mask = ImageChops.logical_xor(mask.convert("1"), one.convert("1")).convert("L")
    mask = mask.resize((size, size), Image.LANCZOS)
    out = Image.new("RGBA", (size, size), INK + (0,))
    out.putalpha(mask)
    return out


def main() -> None:
    img = Image.new("RGBA", (W, H), NIGHT + (255,))
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    g = ImageDraw.Draw(glow)
    for r in range(260, 0, -4):
        a = int(46 * (1 - r / 260))
        g.ellipse((-60 - r, -40 - r, -60 + r, -40 + r), fill=(21, 201, 143, a))
        g.ellipse((W + 40 - r, H + 30 - r, W + 40 + r, H + 30 + r), fill=(59, 110, 240, a))
    img = Image.alpha_composite(img, glow)
    # Omninput's icon (tools/make-icons.py writes it first), as on every screen app.
    icon = Image.open(Path(__file__).resolve().parent.parent / "appletv/OmninputScreen/AssetsMac.xcassets/AppIcon.appiconset/icon-512@2x.png").convert("RGBA")
    img.alpha_composite(icon.resize((140, 140), Image.LANCZOS), (54, (H - 140) // 2))
    fonts = Path("C:/Windows/Fonts")
    bold = ImageFont.truetype(str(fonts / "segoeuib.ttf"), 56)
    light = ImageFont.truetype(str(fonts / "segoeui.ttf"), 40)
    d = ImageDraw.Draw(img)
    d.text((212, 112), "Omninput", font=bold, fill=INK)
    d.text((214, 184), "Screen", font=light, fill=MUTED)
    out = Path(__file__).resolve().parent.parent / "android/app/src/main/res/drawable-xhdpi/banner.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    img.convert("RGB").save(out, optimize=True)
    print(out)


if __name__ == "__main__":
    main()
