"""Draws the Xbox app's logos and splash screen (xbox/package/Assets) from the iPad and iPhone icon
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
    OUT.mkdir(parents=True, exist_ok=True)
    icon = Image.open(ICON).convert("RGBA")
    for name, size in SQUARE.items():
        icon.resize((size, size), Image.LANCZOS).save(OUT / name)
    for name, (w, h) in WIDE.items():
        img = Image.new("RGBA", (w, h), NIGHT)
        side = int(h * 0.7)
        img.alpha_composite(icon.resize((side, side), Image.LANCZOS), ((w - side) // 2, (h - side) // 2))
        img.save(OUT / name)
    print(f"assets in {OUT}")


if __name__ == "__main__":
    main()
