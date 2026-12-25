#!/bin/bash
# Runs the typing keyboard package's tests on a simulator of their own, which is deleted
# afterwards. Results land in build/keyboard-kit-tests.xcresult.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
root=$PWD
model="${1:-iPhone 17}"
runtime=$(xcrun simctl list runtimes -j | python3 -I -c '
import json, sys
model = sys.argv[1]
fits = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"
        and any(d["name"] == model for d in r["supportedDeviceTypes"])]
if not fits: sys.exit(f"error: no installed iOS runtime supports {model}")
print(max(fits, key=lambda r: [int(n) for n in r["version"].split(".")])["identifier"])' "$model")
device=$(xcrun simctl create "EnviousWispr kit tests" "$model" "$runtime")
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
echo "== $model on $runtime ($device)"
rm -rf build/keyboard-kit-tests.xcresult
cd Packages/EnviousWisprKeyboardKit
xcodebuild -scheme EnviousWisprKeyboardKit \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath "$root/.derivedData-kit" \
  -resultBundlePath "$root/build/keyboard-kit-tests.xcresult" -parallel-testing-enabled NO test
