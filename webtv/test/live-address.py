# This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
# If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.
# The hosted TV apps' live addresses, opened over ordinary DNS as a TV opens them. No host mapping: mapping the name
# hides DNS records, which is how a redirect loop got past the December 2026 tests (titan/README.md).
#   python live-address.py <chrome.exe> [<chrome.exe> ...]
import os, re, shutil, socket, struct, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

HOSTS = ("titan.omninput.tv", "vizio.omninput.tv")
NS = "joselyn.ns.cloudflare.com"


def https_records(host):
    """How many HTTPS (type 65) records the zone's own name server gives: any at all sends Chromium to https."""
    name = b"".join(bytes([len(p)]) + p.encode() for p in host.split(".")) + b"\0"
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(5)
        s.sendto(struct.pack(">6H", 7, 0, 1, 0, 0, 0) + name + struct.pack(">2H", 65, 1), (socket.gethostbyname(NS), 53))
        return struct.unpack(">6H", s.recv(2048)[:12])[3]


def opens(job):
    exe, host = job
    profile = tempfile.mkdtemp(prefix="live-address-")
    try:
        page = subprocess.run([exe, "--headless", "--disable-gpu", "--no-first-run", "--mute-audio", f"--user-data-dir={profile}",
                               "--dump-dom", f"http://{host}/"],
                              capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=40).stdout
    except subprocess.TimeoutExpired:
        page = "ERR_TEST_TIMEOUT"
    finally:
        shutil.rmtree(profile, ignore_errors=True)
    error = re.search(r"ERR_[A-Z_]+", page)
    return exe, host, error.group(0) if error else ("" if "<title>Omninput Screen</title>" in page else "another page")


bad = 0
for h in HOSTS:
    n = https_records(h)
    bad += n > 0
    print(f"{'ok  ' if n == 0 else 'FAIL'} {h}: {n} HTTPS records")
with ThreadPoolExecutor(4) as pool:
    for exe, host, error in pool.map(opens, [(e, h) for e in sys.argv[1:] for h in HOSTS]):
        bad += bool(error)
        print(f"{'FAIL ' + error if error else 'ok  '} {host} in {exe}")
sys.exit(1 if bad else 0)
