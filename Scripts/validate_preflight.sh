#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
project=NeonOcean_iOS.xcodeproj
scheme=NeonOcean_iOS
python3 Scripts/validate_target_membership.py
command -v xcodebuild >/dev/null || { echo "Xcode is required; full preflight NOT verified." >&2; exit 1; }
xcodebuild -version
python3 - <<'PY'
import json, pathlib, plistlib, xml.etree.ElementTree as ET
root = pathlib.Path(".")
import sys
sys.path.insert(0, "Scripts")
from validate_target_membership import load_project
project = load_project(root / "NeonOcean_iOS.xcodeproj/project.xcproj")
app, test = project["targets"]
assert app["name"] == "NeonOcean_iOS"
assert test["name"] == "NeonOceanTests" and test["test-host-target"] == app["name"]
assert app["build-settings"]["SWIFT_VERSION"] == "6.0"
assert app["build-settings"]["SWIFT_DEFAULT_ACTOR_ISOLATION"] == "MainActor"
assert test["build-settings"]["SWIFT_VERSION"] == "6.0"
assert app["build-settings"]["IPHONEOS_DEPLOYMENT_TARGET"] == "17.0"
assert {p["product-name"] for p in app["package-product-members"]} == {"ptools", "PToolsBluetooth", "PooToolsMotion", "PToolsTheme", "PToolsConstraintLayout", "PToolsContentState", "PooToolsHud", "PToolsLogging", "PToolsStorage", "PToolsModelCore", "WebRTC"}
assert all(p["package"] == ("WebRTC" if p["product-name"] == "WebRTC" else "PTools") for p in app["package-product-members"])
assert "INFOPLIST_KEY_UIMainStoryboardFile" not in app["build-settings"]
assert not (root / "NeonOcean_iOS/Base.lproj/Main.storyboard").exists()
info = plistlib.loads((root / "NeonOcean_iOS/Info.plist").read_bytes())
assert info["NSBluetoothAlwaysUsageDescription"] and info["NSMotionUsageDescription"]
assert "UISceneStoryboardFile" not in str(info)
assert info["UIApplicationSceneManifest"]["UIApplicationSupportsMultipleScenes"] is False
assert info.get("UIBackgroundModes") == ["bluetooth-central"], "Only BLE central background connection retention is permitted"
scene = (root / "NeonOcean_iOS/Application/SceneDelegate.swift").read_text()
session = (root / "NeonOcean_iOS/Infrastructure/Bluetooth/NODeviceSession.swift").read_text()
assert "func sceneDidEnterBackground(_ scene: UIScene) { coordinator?.pauseForBackground() }" in scene
assert "coordinator?.stopHardware()" in scene.split("func sceneDidDisconnect",1)[1]
pause = session.split("func pauseForBackground()",1)[1].split("func suspend()",1)[0]
assert "snapshot.active=false" in pause and "stopLANEvents()" in pause and "stopFeeding()" in pause
assert "if snapshot.phase != .ready,snapshot.phase != .stopping,operation != nil { disconnectLink() }" in pause
assert "transactionLane?.invalidate()" not in pause and "link = nil" not in pause

scheme = ET.parse(root / "NeonOcean_iOS.xcodeproj/xcshareddata/xcschemes/NeonOcean_iOS.xcscheme")
assert {e.get("BlueprintIdentifier") for e in scheme.iter("BuildableReference")} == {app["id"], test["id"]}
# Xcode 26.3 may omit its development localization from "supported".
# Check the actual union and target resource membership, not serialization order.
loc = project["localizations"]
assert loc["development"] == "en"
assert set(loc["supported"]) | {loc["development"]} == {"Base", "en", "zh-Hans", "zh-Hant"}
assert len(loc["supported"]) == len(set(loc["supported"]))
def variants(nodes, name):
    for node in nodes:
        if node.get("kind") == "variant-group" and node.get("name") == name:
            yield node
        yield from variants(node.get("children", []), name)
for name in ("Localizable.strings", "InfoPlist.strings"):
    groups = list(variants(project["files"], name))
    assert len(groups) == 1 and groups[0]["target-membership"] == ["NeonOcean_iOS/resources"]
    assert {n["path"] for n in groups[0]["children"]} == {f"{lang}.lproj/{name}" for lang in ("en", "zh-Hans", "zh-Hant")}
import re
languages = ["en", "zh-Hans", "zh-Hant"]
keysets = []
for lang in languages:
    path = root / "NeonOcean_iOS/Resources" / (lang + ".lproj") / "Localizable.strings"
    keys = re.findall(r'^"([^"]+)"\s*=', path.read_text(), flags=re.M)
    assert len(keys) == len(set(keys)) and keys
    keysets.append(set(keys))
assert all(keys == keysets[0] for keys in keysets), "Localization key mismatch"
print("Static preflight and localization checks passed.")
PY
args=()
if [[ -n "${NEONOCEAN_QA_RUN_DIR:-}" ]]; then
  args=(-derivedDataPath "$NEONOCEAN_QA_RUN_DIR/DerivedData")
fi
xcodebuild -project "$project" -scheme "$scheme" ${args[@]+"${args[@]}"} -resolvePackageDependencies
python3 - <<'PY'
import json, pathlib
root = pathlib.Path("NeonOcean_iOS.xcodeproj")
import sys
sys.path.insert(0, "Scripts")
from validate_target_membership import load_project
p = load_project(root / "project.xcproj")
expected = p["packages"][0]["version"]["revision"]
lock = json.loads((root / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved").read_text())
pins = [x for x in lock["pins"] if x["identity"] == "ptools"]
assert len(pins) == 1 and pins[0]["state"]["revision"] == expected, "PTools lock does not match requested revision"
print("Resolved PTools:", expected)
webrtc = next(x for x in p["packages"] if x["repository"].endswith("/WebRTC.git"))
wpins = [x for x in lock["pins"] if x["identity"] == "webrtc"]
assert len(wpins) == 1 and wpins[0]["state"]["revision"] == webrtc["version"]["revision"]
print("Resolved WebRTC:", wpins[0]["state"]["revision"])
PY
for configuration in Debug Release; do
  result=()
  if [[ -n "${NEONOCEAN_QA_RUN_DIR:-}" ]]; then result=(-resultBundlePath "$NEONOCEAN_QA_RUN_DIR/${configuration}Simulator.xcresult"); fi
  xcodebuild -project "$project" -scheme "$scheme" ${args[@]+"${args[@]}"} ${result[@]+"${result[@]}"} -disableAutomaticPackageResolution -configuration "$configuration" -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
done
if [[ -z "${NEONOCEAN_TEST_DESTINATION:-}" ]]; then
  echo "Builds finished; set NEONOCEAN_TEST_DESTINATION to run hosted XCTest. Preflight not closed." >&2
  exit 2
fi
result=()
if [[ -n "${NEONOCEAN_QA_RUN_DIR:-}" ]]; then result=(-resultBundlePath "$NEONOCEAN_QA_RUN_DIR/HostedTests.xcresult"); fi
xcodebuild -project "$project" -scheme "$scheme" ${args[@]+"${args[@]}"} ${result[@]+"${result[@]}"} -disableAutomaticPackageResolution -configuration Debug -destination "$NEONOCEAN_TEST_DESTINATION" CODE_SIGNING_ALLOWED=NO test
echo "Host build and XCTest gate passed. Device BLE and motion acceptance still required."
