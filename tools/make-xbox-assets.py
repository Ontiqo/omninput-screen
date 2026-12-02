# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Draws the Xbox app's logos and splash screen (xbox/package/Assets) from Omninput's icon (tools/make-icons.py first; formerly the iPad and iPhone icon
(appletv/OmninputScreen/AssetsIOS.xcassets/AppIcon.appiconset/icon-1024.png): square logos at each size, the wide
tile and the splash with the icon centred on the night background.

python tools/make-xbox-assets.py
"""
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
ICON = ROOT / "appletv/OmninputScreen/AssetsIOS.xcassets/AppIcon.appiconset/icon-1024.png"
OUT = ROOT / "xbox/package/Assets"
NIGHT = (10, 16, 22, 255)

SQUARE = {"StoreLogo.png": 50, "Square44x44Logo.png": 44, "Square150x150Logo.png": 150, "Square44x44Logo.targetsize-24_altform-unplated.png": 24}
WIDE = {"Wide310x150Logo.png": (310, 150), "SplashScreen.png": (620, 300)}


def main() -> None:
    """Omninput's icon (tools/make-icons.py renders its layers first): the gradient with the white screen on the tiles,
    and on the splash the rounded icon on the app's night."""
    OUT.mkdir(parents=True, exist_ok=True)
    res = ROOT / "android/app/src/main/res/drawable-nodpi"
    bg = Image.open(res / "icon_bg.png").convert("RGBA")
    fg = Image.open(res / "icon_fg.png").convert("RGBA")
    square = bg.copy()
    square.alpha_composite(fg)
    for name, size in SQUARE.items():
        square.resize((size, size), Image.LANCZOS).save(OUT / name)
    rounded = Image.open(ROOT / "appletv/OmninputScreen/AssetsMac.xcassets/AppIcon.appiconset/icon-512@2x.png").convert("RGBA")
    for name, (w, h) in WIDE.items():
        if name.startswith("Splash"):
            img = Image.new("RGBA", (w, h), NIGHT)
            side = int(h * 0.7)
            img.alpha_composite(rounded.resize((side, side), Image.LANCZOS), ((w - side) // 2, (h - side) // 2))
        else:
            img = bg.resize((w, w), Image.LANCZOS).crop((0, (w - h) // 2, w, (w - h) // 2 + h))
            img.alpha_composite(fg.resize((h, h), Image.LANCZOS), ((w - h) // 2, 0))
        img.save(OUT / name)
    print(f"assets in {OUT}")


if __name__ == "__main__":
    main()
