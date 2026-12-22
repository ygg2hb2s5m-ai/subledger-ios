"""Build the app as delivered, save four device captures, then run a separate navigation check."""
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess as sp
import time


def sim(*args, timeout=120):
    return sp.check_output(["xcrun", "simctl", *args], text=True, timeout=timeout).strip()


def build(scheme):
    print("Compiling", scheme, flush=True)
    sp.run(["xcodebuild", "-quiet", "-project", "Orbidue.xcodeproj", "-scheme", scheme,
            "-configuration", "Debug", "-destination", "platform=iOS Simulator,id=" + device,
            "-derivedDataPath", str(derived), "build"], check=True, timeout=900)
    app = derived / "Build/Products/Debug-iphonesimulator/Orbidue.app"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    assert info["UIDeviceFamily"] == [1] and info["CFBundleVersion"] == "53"
    assert [f.name for f in (app / "Web").glob("*.html")] == ["index.html"]
    print("Built", scheme, info["CFBundleVersion"], "iPhone only")
    for attempt in range(3):
        try:
            sim("install", device, str(app), timeout=180)
            break
        except (sp.CalledProcessError, sp.TimeoutExpired):
            if attempt == 2:
                raise
            time.sleep(8)
    return info["CFBundleIdentifier"]


def launch(args):
    sim("launch", "--terminate-running-process", device, bundle, "-SmokeTest", *args,
        "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", timeout=190)


def wait_for(file, seconds=90):
    for _ in range(4 * seconds):
        if file.exists():
            return json.loads(file.read_text())
        time.sleep(.25)
    return {"ready": False}


dest = Path("captures")
dest.mkdir(exist_ok=True)
options = []
for key, ds in json.loads(sim("list", "devices", "available", "-j"))["devices"].items():
    version = re.search(r"\.iOS-(\d+)-(\d+)", key)
    if version and int(version[1]) >= 17:
        for d in ds:
            if d["name"].startswith("iPhone"):
                options.append((int(version[1]), int(version[2]), d["name"] in ("iPhone 17 Pro", "iPhone 16 Pro"),
                                d["name"], d["udid"]))
major, minor, _, model, device = max(options)
print("Simulator", model, "iOS", major, minor)
try:
    sim("bootstatus", device, "-b", timeout=360)
except (sp.CalledProcessError, sp.TimeoutExpired):
    # First boot can still be completing system migration. Require install and launch.
    print("Waiting for Simulator through the app installation check")
derived = Path(os.environ["RUNNER_TEMP"]) / "DemoCheck"
bundle = build("Orbidue Duo")
box = Path(sim("get_app_container", device, bundle, "data"))
receipt = box / "tmp/orbidue-smoke.json"
results = {"model": model, "iOS": f"{major}.{minor}", "build": 53, "layouts": {}}
report = dest / "results.json"
cases = {"regular": ["-Duo"], "compact": ["-Duo", "-pose-compact"],
         "table": ["-Duo", "-pose-table"], "standard": []}
for pose, args in cases.items():
    receipt.unlink(missing_ok=True)
    launch(args)
    value = wait_for(receipt)
    time.sleep(4)
    sim("io", device, "screenshot", str(dest / (pose + ".png")))
    print("Layout", pose, value)
    results["layouts"][pose] = value
    report.write_text(json.dumps(results, indent=2))
for pose, v in results["layouts"].items():
    assert v.get("ready") and v["tabs"] == 5 and v["covers"] == 72 and v["pose"] == pose, (pose, v)

# Separate instrumented build. Use the visible controls in WKWebView and only synthetic data.
sim("terminate", device, bundle)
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
assert build("Orbidue") == bundle
probe = Path(sim("get_app_container", device, bundle, "data")) / "tmp/navigation.json"
probe.unlink(missing_ok=True)
launch([])
results["navigation"] = wait_for(probe, 150)
report.write_text(json.dumps(results, indent=2))
print("iPhone → Duo → iPhone", results["navigation"])
if results["navigation"].get("state") != "pass":
    sim("io", device, "screenshot", str(dest / "navigation-error.png"))
    raise RuntimeError("Interaction check failed or timed out")
