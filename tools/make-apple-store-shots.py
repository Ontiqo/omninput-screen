# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Builds the App Store screenshot sets (appletv/store/<device>/) from a screenshot run's captures and the Play
listing's two "computer on the TV" pictures (android/listing/tv-4-computer.png, tv-5-side-by-side.png), which go
first: they show what the app is for. Where a picture's shape differs from the device's, it sits on the store art's
night background.

    python tools/make-apple-store-shots.py <captures dir>

The captures (`<device>-<rest|pin|settings>.png` from simctl, `mac-*-render.png` from the app's -SnapshotTo) come
from a job like the one in STORE_LISTINGS.md's Apple section: Apple TV 4K at 1080p, iPad Pro 13-inch, iPhone Pro Max, iPhone Duo.
"""
import importlib.util
import sys
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
spec = importlib.util.spec_from_file_location("xbox_art", HERE / "make-xbox-store-art.py")
art = importlib.util.module_from_spec(spec)
spec.loader.exec_module(art)

LISTING = ROOT / "android/listing"
COMPUTER = [LISTING / "tv-4-computer.png", LISTING / "tv-5-side-by-side.png"]
SIZES = {  # device: (portrait-or-native size for its own captures, size for the 16:9 computer pictures)
    "appletv": ((1920, 1080), (1920, 1080)),
    "ipad-13": ((2064, 2752), (2752, 2064)),
    "iphone-6.9": ((1320, 2868), (2868, 1320)),
    "iphone-duo": ((1398, 2034), (2034, 1398)),
    "mac": ((2880, 1800), (2880, 1800)),
}
CAPTURE = {"appletv": "tv-{}.png", "ipad-13": "ipad-{}.png", "iphone-6.9": "iphone-{}.png", "iphone-duo": "duo-{}-render.png",
           "mac": "mac-{}-render.png"}


def fit(img: Image.Image, size: tuple[int, int]) -> Image.Image:
    if img.size == size:
        return img.convert("RGB")
    w, h = size
    s = min(w / img.width, h / img.height)
    inner = img.convert("RGB").resize((round(img.width * s), round(img.height * s)), Image.LANCZOS)
    out = art.background(w, h).convert("RGB")
    out.paste(inner, ((w - inner.width) // 2, (h - inner.height) // 2))
    return out


def main() -> None:
    caps = Path(sys.argv[1])
    for device, (own, wide) in SIZES.items():
        # A run of some devices only leaves the others' sets as they are.
        if not (caps / CAPTURE[device].format("rest")).exists():
            continue
        out = ROOT / "appletv/store" / device
        out.mkdir(parents=True, exist_ok=True)
        for old in out.glob("*.png"):
            old.unlink()
        pictures = [("1-computer", Image.open(COMPUTER[0]), wide)]
        for i, shot in ((2, "rest"), (3, "pin")):
            pictures.append((f"{i}-{shot}", Image.open(caps / CAPTURE[device].format(shot)), own))
        pictures.append(("4-side-by-side", Image.open(COMPUTER[1]), wide))
        pictures.append(("5-settings", Image.open(caps / CAPTURE[device].format("settings")), own))
        for name, img, size in pictures:
            p = out / f"{name}.png"
            fit(img, size).save(p, optimize=True)
            print(p, size)


if __name__ == "__main__":
    main()
