# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Draws the App Store's creative assets (appletv/store/creative/): the product page header (3840 x 1646) and the
search results image (3840 x 2560). One idea, no words, logos or prices (Apple's asset rules): a computer's screen
showing on an iPad with an iPhone beside it, inside the art safe area, on the store art's night background.

    python tools/make-apple-creative-assets.py
"""
import importlib.util
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
spec = importlib.util.spec_from_file_location("xbox_art", HERE / "make-xbox-store-art.py")
art = importlib.util.module_from_spec(spec)
spec.loader.exec_module(art)

COMPUTER = ROOT / "android/listing/tv-4-computer.png"
ASSETS = {  # name: (size, art safe area x, y, w, h)
    "header-3840x1646.png": ((3840, 1646), (1097, 493, 1646, 661)),
    "search-3840x2560.png": ((3840, 2560), (836, 765, 2168, 1030)),
}


def rounded(size: tuple[int, int], r: int) -> Image.Image:
    """An antialiased rounded rectangle mask."""
    big = Image.new("L", (size[0] * 2, size[1] * 2), 0)
    ImageDraw.Draw(big).rounded_rectangle((0, 0, size[0] * 2 - 1, size[1] * 2 - 1), r * 2, fill=255)
    return big.resize(size, Image.LANCZOS)


def device(h: int, ratio: float, bezel: float, corner: float) -> Image.Image:
    """A device lying on its side, `h` high, the computer's screen fitted to its display."""
    w = round(h * ratio)
    b = round(h * bezel)
    body = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    body.paste(Image.new("RGBA", (w, h), (86, 98, 108, 255)), (0, 0), rounded((w, h), round(h * corner)))
    e = max(2, round(h * 0.007))
    body.paste(Image.new("RGBA", (w - 2 * e, h - 2 * e), (4, 7, 10, 255)), (e, e), rounded((w - 2 * e, h - 2 * e), round(h * corner) - e))
    inner = (w - 2 * b, h - 2 * b)
    shot = Image.open(COMPUTER).convert("RGB")
    s = min(inner[0] / shot.width, inner[1] / shot.height)
    shot = shot.resize((round(shot.width * s), round(shot.height * s)), Image.LANCZOS)
    screen = Image.new("RGB", inner, (0, 0, 0))
    screen.paste(shot, ((inner[0] - shot.width) // 2, (inner[1] - shot.height) // 2))
    body.paste(screen, (b, b), rounded(inner, max(2, round(h * corner) - b)))
    return body


def place(img: Image.Image, d: Image.Image, x: int, y: int) -> None:
    pad = d.height // 5
    shadow = Image.new("RGBA", (d.width + 2 * pad, d.height + 2 * pad), (0, 0, 0, 0))
    shadow.paste(Image.new("RGBA", d.size, (0, 0, 0, 190)), (pad, pad), d.getchannel("A"))
    shadow = shadow.filter(ImageFilter.GaussianBlur(d.height // 18))
    img.alpha_composite(shadow, (x - pad, y - pad + d.height // 25))
    img.alpha_composite(d, (x, y))


def draw(size: tuple[int, int], safe: tuple[int, int, int, int]) -> Image.Image:
    img = art.background(*size)
    sx, sy, sw, sh = safe
    # An iPad as high as the safe area, and an iPhone overlapping its lower right, the pair centred.
    pad = device(sh, 1.40, 0.035, 0.06)
    phone = device(round(sh * 0.46), 2.05, 0.04, 0.17)
    total = pad.width + round(phone.width * 0.62)
    x = sx + (sw - total) // 2
    place(img, pad, x, sy)
    place(img, phone, x + total - phone.width, sy + sh - phone.height)
    return img.convert("RGB")


if __name__ == "__main__":
    out = ROOT / "appletv/store/creative"
    out.mkdir(parents=True, exist_ok=True)
    for name, (size, safe) in ASSETS.items():
        draw(size, safe).save(out / name, optimize=True)
        print(out / name, (out / name).stat().st_size)
