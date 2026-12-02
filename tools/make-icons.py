# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Omninput Screen's icons on every platform from Omninput's own app icon (the screen apps use the
Omninput icon, the teal-to-blue tile with the white screen, for consistency). The artwork is the Ontiqo design
system's (../ontiqo-company/house/icons/omninput*.svg); this only renders and places it.

Writes:
  appletv/OmninputScreen/AssetsIOS.xcassets/AppIcon.appiconset/icon-1024.png   iPhone and iPad (full bleed)
  appletv/OmninputScreen/AssetsMac.xcassets/AppIcon.appiconset/*               the Mac (Apple's icon grid)
  appletv/OmninputScreen/Assets.xcassets/App Icon & Top Shelf Image.brandassets the Apple TV icon's two layers and
                                                                                its top-shelf banners (the tile and the name)
  android/app/src/main/res/drawable-nodpi/icon.png, icon_fg.png, icon_bg.png  Android (adaptive from 8.0)
  android/app/src/main/res/drawable-anydpi-v26/icon.xml
  android/app/src/main/res/drawable-nodpi/omninput_tile.png                   the resting screen's logo
  xbox/src/omninput-tile.bgra, native-side copy for the kiosk                  the same as raw pixels
Then run make-xbox-assets.py (it reads the tile written here) and make-banner.py.

python tools/make-icons.py
"""
import json
import subprocess
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
HOUSE = ROOT.parent / "ontiqo-company" / "house" / "icons"
CHROME = Path(r"C:\Program Files\Google\Chrome\Application\chrome.exe")
APPLE = ROOT / "appletv" / "OmninputScreen"
RES = ROOT / "android" / "app" / "src" / "main" / "res"
KIOSK = ROOT.parent / "Omninput" / "native" / "cast" / "src" / "omninput-tile.rgba"


def render(svg: Path, w: int, h: int, out: Path) -> Image.Image:
    """The SVG drawn at w x h, transparent behind (headless Chrome, as Omninput's render-app-icons.py)."""
    page = out.with_suffix(".html")
    page.write_text(f'<html><body style="margin:0;background:transparent"><img src="{svg.as_uri()}" width="{w}" height="{h}" style="display:block"></body></html>', encoding="utf-8")
    subprocess.run([str(CHROME), "--headless=new", "--disable-gpu", "--hide-scrollbars", "--allow-file-access-from-files",
                    "--default-background-color=00000000", f"--window-size={w},{h}", f"--screenshot={out}", page.as_uri()], check=True, capture_output=True)
    image = Image.open(out).convert("RGBA")
    if image.size != (w, h):
        raise SystemExit(f"{svg.name}: Chrome drew {image.size}, wanted {w}x{h}")
    return image


def main() -> None:
    with tempfile.TemporaryDirectory() as t:
        tmp = Path(t)
        ios = render(HOUSE / "omninput-ios.svg", 1024, 1024, tmp / "ios.png")
        mac = render(HOUSE / "omninput-1024.svg", 1024, 1024, tmp / "mac.png")
        tile = render(HOUSE / "omninput.svg", 1024, 1024, tmp / "tile.png")
        fg = render(HOUSE / "omninput-android-foreground.svg", 432, 432, tmp / "fg.png")
        bg = render(HOUSE / "omninput-android-background.svg", 432, 432, tmp / "bg.png")
        tv_fg = render(HOUSE / "omninput-android-foreground.svg", 800, 800, tmp / "tvfg.png")
        tv_bg = render(HOUSE / "omninput-android-background.svg", 800, 800, tmp / "tvbg.png")

    # iPhone and iPad: one 1024 image, full bleed (the system rounds it).
    ios.convert("RGB").save(APPLE / "AssetsIOS.xcassets" / "AppIcon.appiconset" / "icon-1024.png")

    # The Mac: Apple's grid with its shadow, every size.
    folder = APPLE / "AssetsMac.xcassets" / "AppIcon.appiconset"
    folder.mkdir(parents=True, exist_ok=True)
    images = []
    for size in [16, 32, 128, 256, 512]:
        for scale in (1, 2):
            name = f"icon-{size}@{scale}x.png"
            mac.resize((size * scale, size * scale), Image.LANCZOS).save(folder / name)
            images.append({"idiom": "mac", "size": f"{size}x{size}", "scale": f"{scale}x", "filename": name})
    (folder / "Contents.json").write_text(json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")

    # Apple TV: the icon's back layer (the gradient) and front layer (the white screen), 400 x 240 and 1280 x 768,
    # each @1x and @2x where tvOS asks; the front centred at the same size as the back's height.
    brand = APPLE / "Assets.xcassets" / "App Icon & Top Shelf Image.brandassets"
    for stack in brand.glob("*.imagestack"):
        for layer in stack.glob("*.imagestacklayer"):
            content = layer / "Content.imageset"
            spec = json.loads((content / "Contents.json").read_text())
            front = "front" in layer.name.lower()
            for img in spec.get("images", []):
                if not img.get("filename"):
                    continue
                target = content / img["filename"]
                w, h = Image.open(target).size
                if front:
                    canvas = Image.new("RGBA", (w, h))
                    side = h
                    canvas.alpha_composite(tv_fg.resize((side, side), Image.LANCZOS), ((w - side) // 2, 0))
                    canvas.save(target)
                elif "back" in layer.name.lower():
                    tv_bg.resize((max(w, h), max(w, h)), Image.LANCZOS).crop(((max(w, h) - w) // 2, (max(w, h) - h) // 2, (max(w, h) - w) // 2 + w, (max(w, h) - h) // 2 + h)).convert("RGB").save(target)
                else:
                    canvas = Image.new("RGBA", (w, h))
                    canvas.alpha_composite(tv_fg.resize((h, h), Image.LANCZOS), ((w - h) // 2, 0))
                    canvas.save(target)

    # Apple TV's top shelf: the night background (make-appletv-assets.py's), the tile and the name, as the resting screen.
    import importlib.util
    spec = importlib.util.spec_from_file_location("appletv_assets", ROOT / "tools" / "make-appletv-assets.py")
    tv = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tv)
    from PIL import ImageDraw, ImageFont
    for folder in ("Top Shelf Image.imageset", "Top Shelf Image Wide.imageset"):
        for target in (brand / folder).glob("top-shelf-*.png"):
            w, h = Image.open(target).size
            img = tv.background(w, h)
            side = int(h * 0.3)
            fonts = Path("C:/Windows/Fonts")
            bold = ImageFont.truetype(str(fonts / "segoeuib.ttf"), int(h * 0.16))
            light = ImageFont.truetype(str(fonts / "segoeui.ttf"), int(h * 0.11))
            d = ImageDraw.Draw(img)
            x = int((w - (side + int(h * 0.08) + d.textlength("Omninput", font=bold))) / 2)
            img.alpha_composite(tile.resize((side, side), Image.LANCZOS), (x, (h - side) // 2))
            tx = x + side + int(h * 0.08)
            d.text((tx, h * 0.33), "Omninput", font=bold, fill=tv.INK)
            d.text((tx + 2, h * 0.52), "Screen", font=light, fill=tv.MUTED)
            img.convert("RGB").save(target)

    # Android: adaptive layers (Android 8 and later) and the tile itself before that.
    nodpi = RES / "drawable-nodpi"
    nodpi.mkdir(exist_ok=True)
    fg.save(nodpi / "icon_fg.png")
    bg.convert("RGB").save(nodpi / "icon_bg.png")
    tile.resize((192, 192), Image.LANCZOS).save(nodpi / "icon.png")
    any26 = RES / "drawable-anydpi-v26"
    any26.mkdir(exist_ok=True)
    (any26 / "icon.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<!-- Omninput\'s icon (tools/make-icons.py), adaptive: the gradient behind, the white screen in front. -->\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@drawable/icon_bg" />\n    <foreground android:drawable="@drawable/icon_fg" />\n'
        '    <monochrome android:drawable="@drawable/icon_fg" />\n</adaptive-icon>\n', encoding="utf-8")
    old = RES / "drawable" / "icon.xml"
    if old.exists():
        old.unlink()

    # The resting screens' logo: the tile, small.
    small = tile.resize((160, 160), Image.LANCZOS)
    small.save(nodpi / "omninput_tile.png")
    small.save(ROOT / "tools" / "omninput-tile-160.png")
    raw = small.resize((128, 128), Image.LANCZOS)
    # Premultiplied BGRA for Direct2D (the Xbox app), straight RGBA for the kiosk's own drawing.
    bgra = bytearray()
    for r, g, b, a in raw.getdata():
        bgra += bytes((b * a // 255, g * a // 255, r * a // 255, a))
    (ROOT / "xbox" / "src" / "omninput-tile.bgra").write_bytes(bytes(bgra))
    KIOSK.write_bytes(raw.tobytes())
    print("icons written")


if __name__ == "__main__":
    main()
