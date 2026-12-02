# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""The Mac app's icon set (Mac Catalyst): the iPad icon on macOS's icon grid, a rounded square 824 of 1024 with a soft
shadow, at every size a Mac asks for. Writes appletv/OmninputScreen/AssetsMac.xcassets (build.sh mac compiles it).

    python tools/make-mac-icon.py
"""
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent.parent / "appletv" / "OmninputScreen"
SOURCE = HERE / "AssetsIOS.xcassets" / "AppIcon.appiconset" / "icon-1024.png"
OUT = HERE / "AssetsMac.xcassets"
SIZES = [16, 32, 128, 256, 512]


def master() -> Image.Image:
    """The 1024 icon: the artwork in a 824 rounded square (macOS's grid), centred a little high over its shadow."""
    canvas = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    body, radius, top = 824, 185, 92
    left = (1024 - body) // 2
    mask = Image.new("L", (body, body), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, body - 1, body - 1), radius=radius, fill=255)
    shadow = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 90), (left, top + 12), mask)
    canvas = Image.alpha_composite(canvas, shadow.filter(ImageFilter.GaussianBlur(14)))
    art = Image.open(SOURCE).convert("RGBA").resize((body, body), Image.LANCZOS)
    canvas.paste(art, (left, top), mask)
    return canvas


def main() -> None:
    icon = master()
    folder = OUT / "AppIcon.appiconset"
    folder.mkdir(parents=True, exist_ok=True)
    images = []
    for size in SIZES:
        for scale in (1, 2):
            px = size * scale
            name = f"icon-{size}@{scale}x.png"
            icon.resize((px, px), Image.LANCZOS).save(folder / name)
            images.append({"idiom": "mac", "size": f"{size}x{size}", "scale": f"{scale}x", "filename": name})
    info = {"author": "xcode", "version": 1}
    (folder / "Contents.json").write_text(json.dumps({"images": images, "info": info}, indent=2) + "\n")
    (OUT / "Contents.json").write_text(json.dumps({"info": info}, indent=2) + "\n")
    print(f"{len(images)} images in {folder}")


if __name__ == "__main__":
    main()
