"""Verify both arm64 builds, then drive the visible model controls in one app session."""
import struct
import sys
import platform
import shutil
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess as sp
import time


def sim(*args, timeout=120):
    return sp.check_output(["xcrun", "simctl", *args], text=True, timeout=timeout).strip()


def build(scheme, save_as):
    print("Compiling", scheme, flush=True)
    sp.run(["xcodebuild", "-quiet", "-project", "Orbidue.xcodeproj", "-scheme", scheme,
            "-configuration", "Debug", "-destination", "platform=iOS Simulator,id=" + device,
            "-derivedDataPath", str(derived), "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", "build"], check=True, timeout=900)
    app = derived / "Build/Products/Debug-iphonesimulator/Orbidue.app"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    assert info["UIDeviceFamily"] == [1] and info["CFBundleVersion"] == "53"
    assert [f.name for f in (app / "Web").glob("*.html")] == ["index.html"]
    print("Built", scheme, info["CFBundleVersion"], "iPhone only")
    sp.run(["xcrun", "lipo", str(app / info["CFBundleExecutable"]), "-verify_arch", "arm64"], check=True)
    shutil.copytree(app, tmp / save_as / "Orbidue.app", dirs_exist_ok=True)
    return info["CFBundleIdentifier"]


def install(folder):
    app = tmp / folder / "Orbidue.app"
    for attempt in range(3):
        try:
            sim("install", device, str(app), timeout=180)
            break
        except (sp.CalledProcessError, sp.TimeoutExpired):
            if attempt == 2:
                raise
            time.sleep(8)



def probe_build():
    bridge = Path("App/OrbidueBridge.swift")
    swift = bridge.read_text()
    assert swift.count('case "appearance":') == 1
    bridge.write_text(swift.replace('case "appearance":', '''case "reviewRotate":
            owner.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        case "reviewState":
            guard let state = body["state"] as? String, state.count <= 128 else { return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("navigation.json")
            try? JSONSerialization.data(withJSONObject: ["state":state]).write(to: file, options: .atomic)
        case "reviewPhoto":
            guard let name = body["name"] as? String,
                  ["compact","regular","table","standard","landscape"].contains(name),
                  let pose = body["pose"] as? String,
                  let tabs = body["tabs"] as? Int, let covers = body["covers"] as? Int,
                  let browser = message.webView else { return }
            let folder = FileManager.default.temporaryDirectory
            browser.takeSnapshot(with: nil) { image, _ in
                guard let bytes = image?.pngData() else { return }
                do {
                    let result: [String: Any] = ["pose":pose, "tabs":tabs, "covers":covers]
                    try bytes.write(to: folder.appendingPathComponent(name + ".png"), options: .atomic)
                    try JSONSerialization.data(withJSONObject: result).write(
                        to: folder.appendingPathComponent(name + ".json"), options: .atomic)
                    browser.evaluateJavaScript("window.reviewSaved = '" + name + "'")
                } catch { print("Could not save screenshot:", error) }
            }
        case "appearance":'''))
    with Path("Web/Orbidue.js").open("a") as script:
        script.write("\n;" + Path("navigation.js").read_text())
    assert build("Orbidue", "probe") == bundle


dest = Path("captures")
dest.mkdir(exist_ok=True)
assert platform.machine() == "arm64", "Apple Silicon runner required"
tmp = Path(os.environ["RUNNER_TEMP"])
derived = tmp / "DemoCheck"
bundle = "app.orbidue.interactive"
phase = sys.argv[1]
state = tmp / "orbidue-device.json"
if phase == "build":
    options = []
    for key, ds in json.loads(sim("list", "devices", "available", "-j"))["devices"].items():
        version = re.search(r"\.iOS-(\d+)-(\d+)", key)
        if version and int(version[1]) >= 17:
            for d in ds:
                if d["name"].startswith("iPhone"):
                    options.append((int(version[1]), int(version[2]), d["name"] in ("iPhone 17 Pro", "iPhone 16 Pro"),
                                    d["name"], d["udid"]))
    state.write_text(json.dumps(max(options)))

major, minor, _, model, device = json.loads(state.read_text())
print("Simulator", model, "iOS", major, minor, platform.machine())
if phase == "build":
    assert build("Orbidue Duo", "baseline") == bundle
    sys.exit(0)
if phase == "probe-build":
    probe_build()
    sys.exit(0)

assert phase == "drive"
results = {"model": model, "iOS": f"{major}.{minor}", "build": 53, "machine": platform.machine(),
           "Xcode": sp.check_output(["xcodebuild", "-version"], text=True).strip(), "layouts": {},
           "capture": "WKWebView.takeSnapshot", "navigation": "pending"}
report = dest / "results.json"
report.write_text(json.dumps(results, indent=2))
cases = ["regular", "compact", "table", "standard", "landscape"]
for attempt in range(2):
    try:
        sim("bootstatus", device, "-b", timeout=360)
    except (sp.CalledProcessError, sp.TimeoutExpired):
        print("Boot status check did not complete. Verifying installation directly.")
    try:
        install("probe")
        folder = Path(sim("get_app_container", device, bundle, "data", timeout=210)) / "tmp"
        for name in cases + ["navigation"]:
            for ext in [".json",".png"]:
                (folder / (name+ext)).unlink(missing_ok=True)
        sim("launch", "--terminate-running-process", device, bundle, "-Duo", "-SmokeTest",
            "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", timeout=240)
        break
    except (sp.CalledProcessError, sp.TimeoutExpired):
        if attempt == 1:
            raise
        print("Retrying simulator boot and installation before test")
        time.sleep(4)

for _ in range(900):
    for name in cases:
        marker = folder / (name + ".json")
        if name in results["layouts"] or not marker.is_file():
            continue
        value = json.loads(marker.read_text())
        raw = (folder / (name + ".png")).read_bytes()
        width, height = struct.unpack(">II", raw[16:24])
        assert raw.startswith(b"\x89PNG\r\n\x1a\n") and raw.endswith(b"IEND\xaeB\x60\x82")
        assert len(raw) > 30000 and width >= 320 and height >= 280
        assert (width > height) == (name == "landscape")
        assert value["tabs"] == 5 and value["covers"] == 72
        assert value["pose"] == ("regular" if name == "landscape" else name)
        (dest / (name + ".png")).write_bytes(raw)
        results["layouts"][name] = dict(value, ready=True, pixels=[width,height])
        print("Layout",name,results["layouts"][name])
        report.write_text(json.dumps(results, indent=2))
    status = folder / "navigation.json"
    if status.exists():
        current = json.loads(status.read_text())["state"]
        if results["navigation"] != current:
            results["navigation"] = current
            report.write_text(json.dumps(results, indent=2))
            print("Navigation",current)
        if current.startswith("fail"):
            raise RuntimeError(current)
        if current == "pass" and len(results["layouts"]) == len(cases):
            break
    time.sleep(.5)
else:
    raise RuntimeError("Timed out waiting for the UI probe")
