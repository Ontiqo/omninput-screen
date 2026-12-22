# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""This screen's panel over a picture, in the app's desktop window (off the screen, loopback only), driven with a remote's,
a keyboard's and a mouse's messages while odp-check casts to it:
  py tests/panel.py target/release/OmninputScreen.exe ../../odp/target/release/odp-check.exe <pictures folder>
A controller (View and Menu held) needs one plugged in: not driven here."""
import ctypes, re, shutil, subprocess, sys, tempfile, time
from ctypes import wintypes as w
from pathlib import Path

exe, check, shots = Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), Path(sys.argv[3])
shots.mkdir(parents=True, exist_ok=True)
u, g = ctypes.windll.user32, ctypes.windll.gdi32
u.SetThreadDpiAwarenessContext.argtypes = [ctypes.c_void_p]
u.SetThreadDpiAwarenessContext(-1)  # as the app: its window in 96-dpi pixels
u.PostMessageW.argtypes = [w.HWND, w.UINT, w.WPARAM, w.LPARAM]
u.GetDC.restype = u.FindWindowW.restype = g.CreateCompatibleDC.restype = g.CreateCompatibleBitmap.restype = ctypes.c_void_p
g.SelectObject.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
g.CreateCompatibleBitmap.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
g.CreateCompatibleDC.argtypes = [ctypes.c_void_p]
g.GetDIBits.argtypes = [ctypes.c_void_p, ctypes.c_void_p, w.UINT, w.UINT, ctypes.c_void_p, ctypes.c_void_p, w.UINT]
u.PrintWindow.argtypes = [w.HWND, ctypes.c_void_p, w.UINT]
work = Path(tempfile.mkdtemp(prefix="omninput-xbox-"))
app = work / exe.name
shutil.copy(exe, app)
import os
env = dict(os.environ, TEMP=str(work), TMP=str(work))
failed = 0


def ok(b, what):
    global failed
    failed += not b
    print("pass" if b else "FAIL", what, flush=True)


a = subprocess.Popen([str(app), "--window", "--local", "--save", str(work / "s"), "--pair"], cwd=work, env=env)
cast = None
try:
    log = work / "omninput-screen-xbox.log"

    def until(find, seconds=20):
        end = time.time() + seconds
        while time.time() < end:
            r = find()
            if r:
                return r
            time.sleep(0.1)

    said = lambda: log.read_text("utf-8", "replace") if log.exists() else ""
    pin = until(lambda: re.findall(r'Pin\(Some\("(\d{6})"\)\)', said()))[-1]
    port = until(lambda: re.findall(rf"127\.0\.0\.1:(\d+)\s+\S+\s+\S+\s+{a.pid}\s", subprocess.run(["netstat", "-ano", "-p", "tcp"], capture_output=True, text=True).stdout))[0]
    hwnd = until(lambda: u.FindWindowW("OmninputScreenXbox", None))
    heard = work / "cast.log"
    cast = subprocess.Popen([str(check), f"127.0.0.1:{port}", pin, "--show", "90", "--name", "Laptop", "--target", "200"], stdout=heard.open("w"), stderr=subprocess.STDOUT)
    ok(until(lambda: "Started" in said()), "the computer shows")
    out = lambda: heard.read_text("utf-8", "replace")

    r = w.RECT()
    u.GetClientRect(hwnd, ctypes.byref(r))
    W, H = r.right, r.bottom

    def picture(name=None):
        time.sleep(0.25)
        dc = u.GetDC(None)
        mem = g.CreateCompatibleDC(dc)
        bmp = g.CreateCompatibleBitmap(dc, W, H)
        g.SelectObject(mem, bmp)
        u.PrintWindow(hwnd, mem, 3)
        head = (ctypes.c_byte * 40)()
        ctypes.memmove(head, (ctypes.c_int32 * 10)(40, W, -H, 1 | 32 << 16, 0, 0, 0, 0, 0, 0), 40)
        buf = ctypes.create_string_buffer(W * H * 4)
        g.GetDIBits(mem, bmp, 0, H, buf, head, 0)
        from PIL import Image
        im = Image.frombuffer("RGB", (W, H), buf, "raw", "BGRX", 0, 1).copy()
        if name:
            im.save(shots / f"{name}.png")
        return im

    # The panel's own colour, right of its title.
    near = lambda p, q: all(abs(a - b) < 12 for a, b in zip(p, q))
    opened = lambda: near(picture().getpixel((W * 850 // 1280, W * 70 // 1280)), (0x12, 0x1C, 0x25))
    line = lambda i: (W * 640 // 1280, W * (122 + 60 * i + 26) // 1280)
    chosen = lambda i: picture().getpixel((W * 860 // 1280, line(i)[1]))[1] > 0x28
    B, A, MENU, UP, DOWN, LEFT, RIGHT = 0xC4, 0xC3, 0xCF, 0xCB, 0xCC, 0xCD, 0xCE

    def key(vk, hold=0.05):
        u.PostMessageW(hwnd, 0x100, vk, 1)
        time.sleep(hold)
        u.PostMessageW(hwnd, 0x101, vk, 1)
        time.sleep(0.15)

    def mouse(x, y, hold=0.05):
        at = int(x) | int(y) << 16
        for m, b, wait in ((0x200, 0, 0.05), (0x201, 1, hold), (0x202, 0, 0.15)):
            u.PostMessageW(hwnd, m, b, at)
            time.sleep(wait)

    time.sleep(1)
    picture("1-hint")
    key(B)
    ok(not opened() and "key 41 true" in out(), "a remote's Back pressed goes to the computer")
    before = out().count("key 41")
    key(B, 1.0)
    ok(opened(), "held, it opens the panel")
    ok(out().count("key 41") == before, "and the computer hears nothing of it")
    picture("2-panel")
    before = out().count("\nkey ")
    for _ in range(3):
        key(RIGHT)
    key(LEFT)
    ok("sound moved 15 ms" in out(), "Right moves the sound 5 ms")
    key(RIGHT, 1.2)
    later = int(re.findall(r"sound moved (-?\d+) ms", out())[-1])
    ok(35 <= later <= 60, f"held, it goes on ({later} ms)")
    picture("3-later")
    key(DOWN)
    key(A)
    picture("4-in-step-off")
    ok(chosen(1), "the second line is chosen")
    key(UP)
    key(A)
    ok(re.findall(r"sound moved (-?\d+) ms", out())[-1] == "0", "A puts it back")
    ok(out().count("\nkey ") == before, "none of these keys reached the computer")
    key(B)
    ok(not opened(), "B closes it")
    key(MENU)
    ok(opened(), "a remote's Menu opens it")
    mouse(*line(0))
    ok(re.findall(r"sound moved (-?\d+) ms", out())[-1] == "-5" or "sound moved 5 ms" in out(), "a click on the timing moves it")
    mouse(W * 100 // 1280, H * 600 // 720)
    ok(not opened(), "a click outside closes it")
    mouse(W // 2, H // 40, 1.0)
    ok(opened(), "the mouse held at the top edge opens it")
    key(0x1B)
    ok(not opened(), "Esc closes it")
    key(0x1B, 1.0)
    ok(not opened(), "a keyboard's Esc held is the computer's")
    u.PostMessageW(hwnd, 0x100, 0x11, 1), u.PostMessageW(hwnd, 0x104, 0x12, 1)
    time.sleep(0.05)
    key(0x24)
    u.PostMessageW(hwnd, 0x101, 0x12, 1), u.PostMessageW(hwnd, 0x101, 0x11, 1)
    ok(opened(), "Ctrl+Alt+Home opens it")
    time.sleep(0.2)
    downs = re.findall(r"^key (\d+) (true|false)", out(), re.M)
    held = {k for k, d in downs if d == "true" and [x for x in downs if x[0] == k][-1][1] == "true"}
    ok(not held, "no key is left down at the computer")
    ok(until(lambda: not opened(), 25), "it goes by itself")
    key(B, 1.0)
    key(DOWN), key(DOWN)
    picture("5-stop")
    pins = said().count("Pin(Some")
    key(A)
    ok(until(lambda: "the screen ended it" in out(), 5) and "Stopped" in said(), "Stop sends the computer away")
    time.sleep(1)
    picture("6-stopped")
    ok(said().count("Pin(Some") == pins, "and no PIN opened")
finally:
    if cast:
        cast.kill()
    a.kill()
    a.wait()
    if failed and (work / "cast.log").exists():
        print((work / "cast.log").read_text("utf-8", "replace")[-1500:])
    shutil.rmtree(work, ignore_errors=True)
sys.exit(failed)
