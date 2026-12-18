# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""LG's icons (webtv/assets/): the Omninput tile centred on one solid colour, as LG's QA asks (square, solid
background with no gradient, logo centred, the same colour as the app tile colour set in Seller Lounge, TILE below).

    python tools/make-lg-icons.py

icon-400.png is the Seller Lounge app icon; icon.png (80) and largeIcon.png (130) go into the package (build.sh).
"""
import importlib.util
import tempfile
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("make_icons", HERE / "make-icons.py")
icons = importlib.util.module_from_spec(spec)
spec.loader.exec_module(icons)

TILE = (0x0A, 0x10, 0x16)  # #0A1016: the app's own background (appinfo bgColor) and the Seller Lounge tile colour
OUT = HERE.parent / "webtv" / "assets"


def main() -> None:
    OUT.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory() as t:
        tile = icons.render(icons.HOUSE / "omninput.svg", 1024, 1024, Path(t) / "tile.png")
    box = tile.getbbox()
    logo = tile.crop(box)
    for name, n in (("icon-400.png", 400), ("icon.png", 80), ("largeIcon.png", 130)):
        out = Image.new("RGB", (n, n), TILE)
        side = round(n * 0.62)
        s = side / max(logo.size)
        lg = logo.resize((round(logo.width * s), round(logo.height * s)), Image.LANCZOS)
        out.paste(lg, ((n - lg.width) // 2, (n - lg.height) // 2), lg)
        out.save(OUT / name, optimize=True)
        print(OUT / name, n)


if __name__ == "__main__":
    main()
