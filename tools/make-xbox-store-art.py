# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Draws the Xbox Store listing art (xbox/store/), in the style of the TV banner (the night background with its two
glows, the Omninput Screen icon, and the name): the 9:16 poster art (1440 x 2160) the Store needs on Xbox, the 1:1
box art (2160 x 2160), the 16:9 super hero art (3840 x 2160: no text, as the Store lays the title over its lower
left, so the icon sits on the right), the titled hero art (1920 x 1080), the branded key art (584 x 800: the title in
its top 3/4), the featured promotional square art (1080 x 1080: no text) and the tile icons (300, 150 and 71).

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
    r0 = int(max(w, h) * 0.7)
    # Each glow on its own layer, so where they meet they blend instead of one cutting the other off.
    for cx, cy, colour in ((0.18, 0.2, (21, 201, 143)), (0.85, 0.9, (59, 110, 240))):
        glow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        g = ImageDraw.Draw(glow)
        for r in range(r0, 0, -max(2, r0 // 120)):
            a = int(70 * (1 - r / r0) ** 2)
            g.ellipse((int(w * cx) - r, int(h * cy) - r, int(w * cx) + r, int(h * cy) + r), fill=colour + (a,))
        img = Image.alpha_composite(img, glow)
    return img


def art(w: int, h: int, area: float = 1.0) -> Image.Image:
    """The icon above the name, centred in the top `area` of the image (branded key art keeps its title in the top
    3/4, where no Store text covers it); sizes follow the width so the poster and the box art match."""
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
    y = (int(h * area) - total) // 2
    img.alpha_composite(icon.resize((s, s), Image.LANCZOS), ((w - s) // 2, y))
    y += s + gap1
    d.text(((w - (name_h[2] - name_h[0])) // 2 - name_h[0], y - name_h[1]), "Omninput", font=bold, fill=INK)
    y += (name_h[3] - name_h[1]) + gap2
    d.text(((w - (sub_h[2] - sub_h[0])) // 2 - sub_h[0], y - sub_h[1]), "Screen", font=light, fill=MUTED)
    return img.convert("RGB")


def hero(w: int, h: int) -> Image.Image:
    """Super hero art: no text; the icon large on the right, clear of the title the Store draws at the lower left."""
    img = background(w, h)
    s = int(h * 0.5)
    icon = Image.open(ICON).convert("RGBA").resize((s, s), Image.LANCZOS)
    img.alpha_composite(icon, (int(w * 0.72) - s // 2, int(h * 0.42) - s // 2))
    return img.convert("RGB")


def square(w: int) -> Image.Image:
    """Featured promotional square art: no text (the Store forbids the title on it); the icon centred."""
    img = background(w, w)
    s = int(w * 0.5)
    img.alpha_composite(Image.open(ICON).convert("RGBA").resize((s, s), Image.LANCZOS), ((w - s) // 2, (w - s) // 2))
    return img.convert("RGB")


def titled(w: int, h: int) -> Image.Image:
    """Titled hero art: the icon and the name side by side, as on the TV banner."""
    img = background(w, h)
    s = int(h * 0.36)
    icon = Image.open(ICON).convert("RGBA").resize((s, s), Image.LANCZOS)
    bold = ImageFont.truetype(str(FONTS / "segoeuib.ttf"), int(h * 0.15))
    light = ImageFont.truetype(str(FONTS / "segoeui.ttf"), int(h * 0.09))
    d = ImageDraw.Draw(img)
    nb, sb = d.textbbox((0, 0), "Omninput", font=bold), d.textbbox((0, 0), "Screen", font=light)
    gap = int(h * 0.06)
    total = s + gap + max(nb[2] - nb[0], sb[2] - sb[0])
    x = (w - total) // 2
    img.alpha_composite(icon, (x, (h - s) // 2))
    tx = x + s + gap
    th = (nb[3] - nb[1]) + int(h * 0.03) + (sb[3] - sb[1])
    ty = (h - th) // 2
    d.text((tx - nb[0], ty - nb[1]), "Omninput", font=bold, fill=INK)
    d.text((tx - sb[0] + int(h * 0.005), ty + (nb[3] - nb[1]) + int(h * 0.03) - sb[1]), "Screen", font=light, fill=MUTED)
    return img.convert("RGB")


def main() -> None:
    out = ROOT / "xbox/store"
    out.mkdir(parents=True, exist_ok=True)
    images = {
        "poster-1440x2160.png": art(1440, 2160),
        "boxart-2160x2160.png": art(2160, 2160),
        "superhero-3840x2160.png": hero(3840, 2160),
        "titled-hero-1920x1080.png": titled(1920, 1080),
        "branded-key-art-584x800.png": art(584, 800, 0.75),
        "promo-square-1080x1080.png": square(1080),
    }
    icon = Image.open(ICON).convert("RGBA")
    for n in (300, 150, 71):
        images[f"tile-{n}.png"] = icon.resize((n, n), Image.LANCZOS)
    for name, img in images.items():
        p = out / name
        img.save(p, optimize=True)
        print(p)


if __name__ == "__main__":
    main()
