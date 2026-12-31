#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""Makes sample.bin (../app/sample.js says what's in it) from draw.js. Run it after changing draw.js.

    python make.py [sample.bin]     needs: pip install playwright imageio-ffmpeg, and Chrome
"""
import base64, json, pathlib, struct, subprocess, sys
import imageio_ffmpeg
from playwright.sync_api import sync_playwright

W, H, FPS, FRAMES, CLIPS = 1920, 1080, 30, 60, 8
here = pathlib.Path(__file__).resolve().parent
out = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else here / "sample.bin"


def access_units(b):
    """The stream cut at its access unit delimiters (x264's aud=1), each without its delimiter."""
    marks = []
    i = b.find(b"\0\0\0\1\x09")
    while i >= 0:
        marks.append(i)
        i = b.find(b"\0\0\0\1\x09", i + 5)
    return [b[a + 6:z] for a, z in zip(marks, marks[1:] + [len(b)])]


clips, codec = [], None
with sync_playwright() as p:
    browser = p.chromium.launch(channel="chrome")
    page = browser.new_page(viewport={"width": W, "height": H})
    page.set_content(f"<canvas width={W} height={H}></canvas>")
    page.add_script_tag(path=str(here / "draw.js"))
    page.evaluate("window.c = document.querySelector('canvas').getContext('2d')")
    for clip in range(CLIPS):
        # High 4.0, no B-frames, one key frame a loop: what a computer running Omninput sends.
        enc = subprocess.Popen(
            [imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-f", "image2pipe", "-c:v", "mjpeg", "-r", str(FPS), "-i", "-",
             "-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p", "-c:v", "libx264", "-preset", "slow", "-crf", "21",
             "-profile:v", "high", "-level", "4.0", "-bf", "0", "-g", str(FRAMES), "-sc_threshold", "0",
             "-x264-params", "aud=1:repeat-headers=1:ref=2:colorprim=bt709:transfer=bt709:colormatrix=bt709", "-f", "h264", "-"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        shots = [base64.b64decode(page.evaluate(
            "([k, t]) => { draw(c, k, t); return document.querySelector('canvas').toDataURL('image/jpeg', 0.97).split(',')[1] }",
            [clip, f / FRAMES])) for f in range(FRAMES)]
        stream, _ = enc.communicate(b"".join(shots))
        units = access_units(stream)
        assert enc.returncode == 0 and len(units) == FRAMES, (enc.returncode, len(units))
        sps = units[0].index(b"\0\0\0\1\x67") + 5
        codec = "avc1." + units[0][sps:sps + 3].hex()
        clips.append(units)
    browser.close()

head = json.dumps({"w": W, "h": H, "fps": FPS, "codec": codec, "clips": [[len(u) for u in c] for c in clips]}, separators=(",", ":")).encode()
out.write_bytes(struct.pack("<I", len(head)) + head + b"".join(u for c in clips for u in c))
print(out, out.stat().st_size, codec)
