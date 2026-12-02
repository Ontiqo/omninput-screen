# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""The Titan OS store pictures (titan/assets), from the same artwork as the other screen apps, to Titan's App Assets
guide (docs.titanos.tv/app-assets-specifications):
  icon-1024.png          the main icon (Home Screen), 1024 x 1024, no transparency: the resting screen's night
                         background with its glows and the Omninput tile in the middle
  store-960x540.png      the App Store icon (Apps page, search), 960 x 540, no transparency: the tile and the name
  logo-512.png           the logo on a transparent background, 512 high, cropped tight: the tile
  background-1920x1080.png  the app's detail page background

python tools/make-titan-assets.py
"""
import importlib.util
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "titan" / "assets"


def load(name: str, file: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / "tools" / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main() -> None:
    icons = load("make_icons", "make-icons.py")
    tv = load("appletv_assets", "make-appletv-assets.py")
    OUT.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as t:
        tile = icons.render(icons.HOUSE / "omninput.svg", 1024, 1024, Path(t) / "tile.png").convert("RGBA")

    img = tv.background(1024, 1024)
    img.alpha_composite(tile.resize((480, 480), Image.LANCZOS), (272, 272))
    img.convert("RGB").save(OUT / "icon-1024.png", optimize=True)

    w, h = 960, 540
    img = tv.background(w, h)
    s = 220
    fonts = Path("C:/Windows/Fonts")
    bold = ImageFont.truetype(str(fonts / "segoeuib.ttf"), 76)
    light = ImageFont.truetype(str(fonts / "segoeui.ttf"), 52)
    d = ImageDraw.Draw(img)
    gap = 40
    x = int((w - (s + gap + d.textlength("Omninput", font=bold))) / 2)
    img.alpha_composite(tile.resize((s, s), Image.LANCZOS), (x, (h - s) // 2))
    d.text((x + s + gap, h * 0.33), "Omninput", font=bold, fill=tv.INK)
    d.text((x + s + gap + 2, h * 0.5), "Screen", font=light, fill=tv.MUTED)
    img.convert("RGB").save(OUT / "store-960x540.png", optimize=True)

    logo = tile.crop(tile.getbbox()).resize((512, 512), Image.LANCZOS)
    logo.save(OUT / "logo-512.png", optimize=True)

    tv.background(1920, 1080).convert("RGB").save(OUT / "background-1920x1080.png", optimize=True)
    print("titan assets written to", OUT)


if __name__ == "__main__":
    main()
