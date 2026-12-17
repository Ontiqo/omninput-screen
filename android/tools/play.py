"""Google Play for Omninput Screen (app.omninput.screen), through the Play Developer API.

    py tools/play.py upload app/build/outputs/bundle/release/app-release.aab [--track production] [--status draft|completed] [--notes "..."]
    py tools/play.py release [--track production]     a track's draft release made "completed" (sent with the next review)
    py tools/play.py tracks                           what each track holds
    py tools/play.py listing                          the store listing from listing/LISTING.md, and its images

The service account play-api@ontiqo-play (Admin in Play Console) signs in with its key, Keys and Secrets\\
ontiqo-play-7e576a09a8dc.json, read here and never copied anywhere (remote-compute skill, google-play.md).
The app itself is created once in Play Console (the API can't); everything after goes through here.
"""
import argparse, base64, json, pathlib, sys, time, urllib.error, urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent  # android/
KEY = ROOT.parent.parent / "Keys and Secrets" / "ontiqo-play-7e576a09a8dc.json"
PKG = "app.omninput.screen"
API = f"https://androidpublisher.googleapis.com/androidpublisher/v3/applications/{PKG}"
UPLOAD = f"https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/{PKG}"


def token():
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import padding
    sa = json.loads(KEY.read_text(encoding="utf-8"))
    b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()
    now = int(time.time())
    head = b64(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
    body = b64(json.dumps({"iss": sa["client_email"], "scope": "https://www.googleapis.com/auth/androidpublisher",
                           "aud": sa["token_uri"], "iat": now, "exp": now + 3600}).encode())
    key = serialization.load_pem_private_key(sa["private_key"].encode(), None)
    sig = b64(key.sign(f"{head}.{body}".encode(), padding.PKCS1v15(), hashes.SHA256()))
    data = urllib.parse.urlencode({"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                                   "assertion": f"{head}.{body}.{sig}"}).encode()
    return json.load(urllib.request.urlopen(urllib.request.Request(sa["token_uri"], data=data)))["access_token"]


TOKEN = None


def call(method, url, body=None, raw=None, ctype="application/json"):
    global TOKEN
    TOKEN = TOKEN or token()
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": f"Bearer {TOKEN}", "Content-Type": ctype})
    try:
        with urllib.request.urlopen(req, timeout=600) as r:
            text = r.read()
            return json.loads(text) if text else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {url.split(PKG)[-1]}: {e.code} {e.read().decode()[:800]}")


def edit(fn):
    e = call("POST", f"{API}/edits", {})["id"]
    out = fn(e)
    call("POST", f"{API}/edits/{e}:commit")
    return out


def upload(a):
    aab = pathlib.Path(a.file)
    def go(e):
        b = call("POST", f"{UPLOAD}/edits/{e}/bundles?uploadType=media", raw=aab.read_bytes(), ctype="application/octet-stream")
        vc = b["versionCode"]
        print("uploaded", aab.name, "versionCode", vc, "sha256", b.get("sha256", "")[:16])
        rel = {"versionCodes": [str(vc)], "status": a.status}
        if a.name:
            rel["name"] = a.name
        if a.notes:
            rel["releaseNotes"] = [{"language": "en-US", "text": a.notes}]
        call("PUT", f"{API}/edits/{e}/tracks/{a.track}", {"track": a.track, "releases": [rel]})
        print(f"track {a.track}: {vc} ({a.status})")
        return vc
    edit(go)


def tracks(_):
    def go(e):
        for t in call("GET", f"{API}/edits/{e}/tracks").get("tracks", []):
            print(t["track"], json.dumps(t.get("releases", []))[:300])
    e = call("POST", f"{API}/edits", {})["id"]
    go(e)
    call("DELETE", f"{API}/edits/{e}")


def release(a):
    """Rolls out the track's draft release (Play reviews it first while the app is new)."""
    def go(e):
        t = call("GET", f"{API}/edits/{e}/tracks/{a.track}")
        rels = t.get("releases", [])
        if not any(r.get("status") == "draft" for r in rels):
            sys.exit(f"no draft on {a.track}: {json.dumps(rels)[:300]}")
        for r in rels:
            if r.get("status") == "draft":
                r["status"] = "completed"
        call("PUT", f"{API}/edits/{e}/tracks/{a.track}", {"track": a.track, "releases": rels})
        print(f"track {a.track}:", [(r.get("versionCodes"), r["status"]) for r in rels])
    edit(go)


def listing(_):
    """The en-US store listing from listing/LISTING.md (name, short and full description), the contact details, and
    the images in listing/: icon, feature graphic, TV banner and screenshots for TV, phone and tablet."""
    import re
    d = ROOT / "listing"
    md = (d / "LISTING.md").read_text(encoding="utf-8")
    title = re.search(r"\*\*App name\*\*[^\n]*: (.+)", md).group(1).strip()
    short = re.search(r"\*\*Short description\*\*[^\n]*\n(.+)", md).group(1).strip()
    full = re.search(r"\*\*Full description\*\*[^\n]*\n\n(.+?)\n\n\*\*Category", md, re.S).group(1)
    # Paragraphs are wrapped at 120 in the file: join each one's lines (list items keep their own line).
    paras = []
    for block in full.split("\n\n"):
        items, cur = [], ""
        for line in block.split("\n"):
            if line.startswith("- ") and cur:
                items.append(cur)
                cur = line
            else:
                cur = (cur + " " + line.strip()) if cur else line
        items.append(cur)
        paras.append("\n".join(items))
    full = "\n\n".join(paras)
    assert len(title) <= 30 and len(short) <= 80 and len(full) <= 4000, (len(title), len(short), len(full))
    images = {
        "icon": ["icon-512.png"],
        "featureGraphic": ["feature-1024x500.png"],
        "tvBanner": ["tv-banner-1280x720.png"],
        "tvScreenshots": sorted(f.name for f in d.glob("tv-[0-9]-*.png")),
        "phoneScreenshots": sorted(f.name for f in d.glob("phone-*.png")),
        "sevenInchScreenshots": sorted(f.name for f in d.glob("tablet-*.png")),
        "tenInchScreenshots": sorted(f.name for f in d.glob("tablet-*.png")),
    }
    def go(e):
        call("PATCH", f"{API}/edits/{e}/details", {"defaultLanguage": "en-US", "contactEmail": "support@ontiqo.com",
                                                    "contactWebsite": "https://omninput.app"})
        call("PUT", f"{API}/edits/{e}/listings/en-US", {"language": "en-US", "title": title,
             "shortDescription": short, "fullDescription": full})
        for kind, files in images.items():
            call("DELETE", f"{API}/edits/{e}/listings/en-US/{kind}")
            for f in files:
                call("POST", f"{UPLOAD}/edits/{e}/listings/en-US/{kind}?uploadType=media", raw=(d / f).read_bytes(), ctype="image/png")
            print(kind, len(files))
    edit(go)
    print("listing en-US:", title, f"(short {len(short)}, full {len(full)})")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    u = sub.add_parser("upload")
    u.add_argument("file")
    u.add_argument("--track", default="internal", choices=["internal", "alpha", "beta", "production"])
    u.add_argument("--notes", default="")
    u.add_argument("--status", default="draft", choices=["draft", "completed"])
    u.add_argument("--name", default="")
    sub.add_parser("tracks")
    r = sub.add_parser("release")
    r.add_argument("--track", default="internal", choices=["internal", "alpha", "beta", "production"])
    sub.add_parser("listing")
    a = ap.parse_args()
    {"upload": upload, "tracks": tracks, "release": release, "listing": listing}[a.cmd](a)


if __name__ == "__main__":
    import urllib.parse
    main()
