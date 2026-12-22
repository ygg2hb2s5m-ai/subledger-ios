"""Recreate the v53 WKWebView payload from the public, pinned demo in a temporary workspace."""
import base64
import concurrent.futures
import hashlib
import json
import re
import subprocess
from pathlib import Path

ROOT = "https://orbidue-demo.russet-seal-5787.chatgpt.site"
manifest = json.loads(Path("manifest.json").read_text())
web = Path("Web")


def digest(data):
    return hashlib.sha256(data).hexdigest()


def download(path):
    if not re.fullmatch(r"/(assets|iphone)/[a-z0-9.-]+", path):
        raise ValueError(path)
    raw = subprocess.check_output([
        "curl", "--proto", "=https", "--fail", "--silent", "--show-error",
        "--max-time", "40", "--retry", "2", ROOT + path,
    ])
    if digest(raw) != manifest["assets"][path]:
        raise ValueError("Public demo dependency changed: " + path)
    return path, raw


with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
    sources = dict(pool.map(download, manifest["assets"]))
print("Verified", len(sources), "public resources by SHA-256", flush=True)


def image(path, kind):
    return "data:image/" + kind + ";base64," + base64.b64encode(sources[path]).decode()


(web / "Icon.png").write_bytes(sources[manifest["icon"]])
(web / "Icons.js").write_bytes(sources["/assets/icons.js"])
for mode, paths in manifest["styles"].items():
    styles = "\n\n".join(sources[x].decode() for x in paths)
    styles = re.sub(r"/assets/\w+\.jpg", lambda m: image(m[0], "jpeg"), styles)
    (web / (mode + ".css")).write_text(styles)

covers = {name: image(url, "webp") for name, url in manifest["covers"].items()}
assert len(covers) == len(set(covers.values())) == 72
(web / "Artwork.js").write_text(
    "// Local WebP originals, kept canvas-readable under a file URL.\n"
    "window.orbidueCovers = Object.freeze(" + json.dumps(covers, indent=2) + ");\n"
)
base = sources[manifest["source"]].decode()
base = re.sub(r'"?([a-z]+\d*)"?\s*:\s*"(/assets/\w+\.webp)"',
              lambda m: m[1] + ": window.orbidueCovers." + m[1], base)
lines = base.splitlines(keepends=True)
for change in reversed(json.loads(Path("layout-changes.json").read_text())):
    lines[change["start"]:change["end"]] = [change["new"]]
js = "".join(lines)
assert digest(js.encode()) == manifest["expected"]["Orbidue.js"]
for name, wanted in manifest["expected"].items():
    if name != "Orbidue.js" and digest((web / name).read_bytes()) != wanted:
        raise ValueError("Bundle mismatch: " + name)
print("All v53 web files match the original build. Disabling feedback for this run.", flush=True)
js, count = re.subn(r"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}", "feedback-disabled-for-ci", js)
assert count == 1
(web / "Orbidue.js").write_text(js)
entry = web / "index.html"
header = entry.read_text().replace("connect-src https://api.web3forms.com/submit;", "connect-src 'none';")
assert "connect-src 'none';" in header
entry.write_text(header)
