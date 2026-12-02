# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Draws the Apple TV app's icon and top-shelf images (appletv/OmninputScreen/Assets.xcassets) from the Omninput mark:
a layered icon (the night background with its glows behind, the white mark in front: tvOS moves them apart for
depth), and the top-shelf banners with the mark and the name; and the iPad and iPhone icon (AssetsIOS.xcassets: one
1024 image, the same two layers flattened).

python tools/make-appletv-assets.py <path to omninput-mark-1.svg>
"""
import json
import re
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

NIGHT = (10, 16, 22)
INK = (233, 241, 245)
MUTED = (163, 179, 189)
OUT = Path(__file__).resolve().parent.parent / "appletv/OmninputScreen/Assets.xcassets"


def mark(svg: str, size: int) -> Image.Image:
    d = re.search(r' d="([^"]+)"', svg).group(1)
    scale = 4 * size / 24
    mask = Image.new("1", (size * 4, size * 4), 0)
    for sub in re.findall(r"M[^MZ]*Z?", d):
        pts = [(float(x) * scale, float(y) * scale) for x, y in re.findall(r"(-?[\d.]+),(-?[\d.]+)", sub)]
        one = Image.new("1", mask.size, 0)
        ImageDraw.Draw(one).polygon(pts, fill=1)
        mask = ImageChops.logical_xor(mask, one)
    out = Image.new("RGBA", (size, size), INK + (0,))
    out.putalpha(mask.convert("L").resize((size, size), Image.LANCZOS))
    return out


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


def front(svg: str, w: int, h: int) -> Image.Image:
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    s = int(h * 0.5)
    img.alpha_composite(mark(svg, s), ((w - s) // 2, (h - s) // 2))
    return img


def banner(svg: str, w: int, h: int) -> Image.Image:
    img = background(w, h)
    s = int(h * 0.3)
    fonts = Path("C:/Windows/Fonts")
    bold = ImageFont.truetype(str(fonts / "segoeuib.ttf"), int(h * 0.16))
    light = ImageFont.truetype(str(fonts / "segoeui.ttf"), int(h * 0.11))
    d = ImageDraw.Draw(img)
    name_w = d.textlength("Omninput", font=bold)
    total = s + int(h * 0.08) + name_w
    x = int((w - total) / 2)
    img.alpha_composite(mark(svg, s), (x, (h - s) // 2))
    tx = x + s + int(h * 0.08)
    d.text((tx, h * 0.33), "Omninput", font=bold, fill=INK)
    d.text((tx + 2, h * 0.52), "Screen", font=light, fill=MUTED)
    return img


def save(img: Image.Image, folder: Path, name: str, opaque: bool) -> str:
    folder.mkdir(parents=True, exist_ok=True)
    (img.convert("RGB") if opaque else img).save(folder / name, optimize=True)
    return name


def contents(folder: Path, data: dict) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "Contents.json").write_text(json.dumps({**data, "info": {"author": "xcode", "version": 1}}, indent=2), encoding="utf-8")


def imagestack(svg: str, folder: Path, sizes: list) -> None:
    """A layered icon: Back (the background) and Front (the mark), each at the given (w, h, scale) sizes."""
    contents(folder, {"layers": [{"filename": "Front.imagestacklayer"}, {"filename": "Back.imagestacklayer"}]})
    for layer, draw, opaque in (("Front", front, False), ("Back", background, True)):
        lf = folder / f"{layer}.imagestacklayer"
        contents(lf, {})
        images = []
        for w, h, scale in sizes:
            name = save(draw(svg, w * scale, h * scale) if draw is front else draw(w * scale, h * scale), lf / "Content.imageset", f"{layer.lower()}-{w}x{h}@{scale}x.png", opaque)
            images.append({"idiom": "tv", "filename": name, "scale": f"{scale}x"})
        contents(lf / "Content.imageset", {"images": images})


def main() -> None:
    svg = Path(sys.argv[1]).read_text(encoding="utf-8")
    contents(OUT, {})
    brand = OUT / "App Icon & Top Shelf Image.brandassets"
    imagestack(svg, brand / "App Icon.imagestack", [(400, 240, 1), (400, 240, 2)])
    imagestack(svg, brand / "App Icon - App Store.imagestack", [(1280, 768, 1)])
    for folder, (w, h) in (("Top Shelf Image.imageset", (1920, 720)), ("Top Shelf Image Wide.imageset", (2320, 720))):
        images = [{"idiom": "tv", "filename": save(banner(svg, w * s, h * s), brand / folder, f"top-shelf-{w}x{h}@{s}x.png", True), "scale": f"{s}x"} for s in (1, 2)]
        contents(brand / folder, {"images": images})
    contents(brand, {"assets": [
        {"size": "1280x768", "idiom": "tv", "filename": "App Icon - App Store.imagestack", "role": "primary-app-icon"},
        {"size": "400x240", "idiom": "tv", "filename": "App Icon.imagestack", "role": "primary-app-icon"},
        {"size": "2320x720", "idiom": "tv", "filename": "Top Shelf Image Wide.imageset", "role": "top-shelf-image-wide"},
        {"size": "1920x720", "idiom": "tv", "filename": "Top Shelf Image.imageset", "role": "top-shelf-image"},
    ]})
    # iPad and iPhone: one opaque 1024 icon (the system rounds its corners).
    ios = OUT.parent / "AssetsIOS.xcassets"
    contents(ios, {})
    icon = Image.alpha_composite(background(1024, 1024), front(svg, 1024, 1024))
    name = save(icon, ios / "AppIcon.appiconset", "icon-1024.png", True)
    contents(ios / "AppIcon.appiconset", {"images": [{"idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": name}]})
    print(OUT)


if __name__ == "__main__":
    main()
