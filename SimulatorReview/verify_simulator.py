"""Build the app as delivered, save four device captures, then run a separate navigation check."""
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


def launch(args):
    sim("launch", "--terminate-running-process", device, bundle, "-SmokeTest", *args,
        "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", timeout=190)


def wait_for(file, seconds=180):
    for _ in range(4 * seconds):
        if file.exists():
            return json.loads(file.read_text())
        time.sleep(.25)
    return {"ready": False}


def capture(name):
    # Some hosted simctl processes stall after the PNG is already on disk.
    # Keep only complete images. Never confuse a stale file with a fresh frame.
    for attempt in range(2):
        candidate = tmp / (name + "-" + str(attempt) + ".png")
        candidate.unlink(missing_ok=True)
        try:
            sim("io", device, "screenshot", str(candidate), timeout=210)
        except (sp.TimeoutExpired, sp.CalledProcessError) as exc:
            print("Checking screenshot after simctl error:", exc)
        raw = candidate.read_bytes() if candidate.is_file() else b""
        if (len(raw) > 30000 and raw.startswith(b"\x89PNG\r\n\x1a\n")
                and raw.endswith(b"IEND\xaeB`\x82")):
            candidate.replace(dest / (name + ".png"))
            print("Captured", name, len(raw), "bytes")
            return
        time.sleep(4)
    raise RuntimeError("Missing or incomplete simulator screenshot: " + name)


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
    results = {"model": model, "iOS": f"{major}.{minor}", "build": 53, "machine": platform.machine(),
               "Xcode": sp.check_output(["xcodebuild", "-version"],text=True).strip(), "layouts": {}}
    report.write_text(json.dumps(results, indent=2))
    sys.exit(0)

results = json.loads(report.read_text())
box = Path(sim("get_app_container", device, bundle, "data"))
receipt = box / "tmp/orbidue-smoke.json"
cases = {"regular": ["-Duo"], "compact": ["-Duo", "-pose-compact"],
         "table": ["-Duo", "-pose-table"], "standard": []}
if phase in cases:
    pose = phase
    args = cases[pose]
    receipt.unlink(missing_ok=True)
    launch(args)
    value = wait_for(receipt)
    print("Layout", pose, value)
    results["layouts"][pose] = value
    report.write_text(json.dumps(results, indent=2))
    time.sleep(4)
    capture(pose)
    assert value.get("ready") and value["tabs"] == 5 and value["covers"] == 72 and value["pose"] == pose, (pose, value)
    sys.exit(0)

assert phase == "navigation" and set(results["layouts"]) == set(cases)
sim("terminate", device, bundle)
install("probe")
probe = Path(sim("get_app_container", device, bundle, "data")) / "tmp/navigation.json"
probe.unlink(missing_ok=True)
launch([])
results["navigation"] = wait_for(probe, 240)
report.write_text(json.dumps(results, indent=2))
print("iPhone → Duo → iPhone", results["navigation"])
if results["navigation"].get("state") != "pass":
    capture("navigation-error")
    raise RuntimeError("Interaction check failed or timed out")
