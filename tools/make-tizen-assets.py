# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""The Samsung TV app's pictures (tizen/app), from the same artwork as the other screen apps:
  icon.png               the Smart Hub icon, 512 x 423: the resting screen's night background with its glows and
                         the Omninput tile in the middle
  omninput-tile.png      the resting screen's logo (make-icons.py's tile, 160 x 160)

python tools/make-tizen-assets.py
"""
import importlib.util
import shutil
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "tizen" / "app"


def load(name: str, file: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / "tools" / file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main() -> None:
    icons = load("make_icons", "make-icons.py")
    tv = load("appletv_assets", "make-appletv-assets.py")
    with tempfile.TemporaryDirectory() as t:
        tile = icons.render(icons.HOUSE / "omninput.svg", 1024, 1024, Path(t) / "tile.png")
    w, h = 512, 423
    img = tv.background(w, h)
    side = 240
    img.alpha_composite(tile.resize((side, side), Image.LANCZOS), ((w - side) // 2, (h - side) // 2))
    img.convert("RGB").save(APP / "icon.png", optimize=True)
    shutil.copyfile(ROOT / "tools" / "omninput-tile-160.png", APP / "omninput-tile.png")
    print("tizen assets written")


if __name__ == "__main__":
    main()
