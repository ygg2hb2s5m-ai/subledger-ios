"""Collect native WKWebView snapshots in the Apple Silicon Simulator, then verify navigation."""
import sys
import struct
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


def launch(args):
    sim("launch", "--terminate-running-process", device, bundle, "-SmokeTest", *args,
        "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", timeout=190)


def wait_for(file, seconds=180):
    for _ in range(4 * seconds):
        if file.exists():
            return json.loads(file.read_text())
        time.sleep(.25)
    return {"ready": False}


def capture(name, source):
    # Read only an atomically completed image from this launch. No simctl io dependency.
    for _ in range(480):
        if source.is_file():
            raw = source.read_bytes()
            assert raw.startswith(b"\x89PNG\r\n\x1a\n") and raw.endswith(b"IEND\xaeB\x60\x82")
            width, height = struct.unpack(">II", raw[16:24])
            assert width >= 320 and height >= 280 and len(raw) > 30000
            if name == "landscape":
                assert width > height, (width, height)
            (dest / (name + ".png")).write_bytes(raw)
            print("WKWebView", name, width, height, len(raw))
            return [width, height]
        time.sleep(.25)
    raise RuntimeError("Timeout waiting for the native viewport: " + name)


dest = Path("captures")
dest.mkdir(exist_ok=True)
assert platform.machine() == "arm64", "Apple Silicon runner required"
tmp = Path(os.environ["RUNNER_TEMP"])
derived = tmp / "DemoCheck"
phase = sys.argv[1]
report = dest / "results.json"
options = []
for key, ds in json.loads(sim("list", "devices", "available", "-j"))["devices"].items():
    version = re.search(r"\.iOS-(\d+)-(\d+)", key)
    if version and int(version[1]) >= 17:
        for d in ds:
            if d["name"].startswith("iPhone"):
                options.append((int(version[1]), int(version[2]), d["name"] in ("iPhone 17 Pro", "iPhone 16 Pro"),
                                d["name"], d["udid"]))
major, minor, _, model, device = max(options)
print("Simulator", model, "iOS", major, minor, platform.machine())
bundle = "app.orbidue.interactive"
if phase == "build":
    assert build("Orbidue Duo", "baseline") == bundle
    sys.exit(0)
if phase == "probe-build":
    bridge = Path("App/OrbidueBridge.swift")
    swift = bridge.read_text()
    assert swift.count('case "appearance":') == 1
    bridge.write_text(swift.replace('case "appearance":', '''case "layoutProbe":
                guard let state = body["state"] as? String, ["pass", "fail"].contains(state) else { return }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("navigation.json")
                try? JSONSerialization.data(withJSONObject: ["state":state]).write(to: file, options: .atomic)
            case "appearance":'''))
    with Path("Web/Orbidue.js").open("a") as script:
        script.write("\n;" + Path("navigation.js").read_text())
    assert build("Orbidue", "probe") == bundle
    sys.exit(0)

if phase == "boot":
    try:
        sim("bootstatus", device, "-b", timeout=360)
    except (sp.CalledProcessError, sp.TimeoutExpired):
        print("Waiting for Simulator through the app installation check")
    install("baseline")
    results = {"capture": "WKWebView.takeSnapshot", "model": model, "iOS": f"{major}.{minor}", "build": 53, "machine": platform.machine(),
               "Xcode": sp.check_output(["xcodebuild", "-version"],text=True).strip(), "layouts": {}}
    report.write_text(json.dumps(results, indent=2))
    sys.exit(0)

results = json.loads(report.read_text())
box = Path(sim("get_app_container", device, bundle, "data"))
receipt = box / "tmp/orbidue-smoke.json"
cases = {"regular": ["-Duo"], "compact": ["-Duo", "-pose-compact"],
         "table": ["-Duo", "-pose-table"], "standard": []}
if phase == "landscape":
    cases["landscape"] = ["-Duo", "-ReviewLandscape"]
if phase in cases:
    pose = phase
    args = cases[pose]
    receipt.unlink(missing_ok=True)
    source = box / "tmp/viewport.png"
    source.unlink(missing_ok=True)
    launch(args + ["-ReviewViewport"])
    value = wait_for(receipt)
    print("Layout", pose, value)
    results["layouts"][pose] = value
    report.write_text(json.dumps(results, indent=2))
    value["pixels"] = capture(pose, source)
    report.write_text(json.dumps(results, indent=2))
    expected = "regular" if pose == "landscape" else pose
    assert value.get("ready") and value["tabs"] == 5 and value["covers"] == 72 and value["pose"] == expected, (pose, value)
    sys.exit(0)

assert phase == "navigation" and set(cases).issubset(results["layouts"])
sim("terminate", device, bundle, timeout=240)
install("probe")
probe = Path(sim("get_app_container", device, bundle, "data")) / "tmp/navigation.json"
probe.unlink(missing_ok=True)
launch([])
results["navigation"] = wait_for(probe, 240)
report.write_text(json.dumps(results, indent=2))
print("iPhone → Duo → iPhone", results["navigation"])
if results["navigation"].get("state") != "pass":
    raise RuntimeError("Interaction check failed or timed out")
