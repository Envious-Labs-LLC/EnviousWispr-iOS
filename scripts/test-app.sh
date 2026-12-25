#!/bin/bash
# Builds the app and keyboard and runs the UI tests on a simulator of their own, so the
# setup steps are always tested from a clean iPhone. Results land in build/ui-tests.xcresult.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
model="${1:-iPhone 17}"
runtime=$(xcrun simctl list runtimes -j | python3 -I -c '
import json, sys
model = sys.argv[1]
fits = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"
        and any(d["name"] == model for d in r["supportedDeviceTypes"])]
if not fits: sys.exit(f"error: no installed iOS runtime supports {model}")
print(max(fits, key=lambda r: [int(n) for n in r["version"].split(".")])["identifier"])' "$model")
device=$(xcrun simctl create "EnviousWispr UI tests" "$model" "$runtime")
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
echo "== $model on $runtime ($device)"
tuist generate --no-open
xcrun simctl bootstatus "$device" -b >/dev/null
# On a new simulator this service always quits ("Simulator is not supported"), and Settings
# waits for it forever before it opens an app's page. Without the service Settings moves on.
xcrun simctl spawn "$device" launchctl bootout \
  "user/$(id -u)/com.apple.managedappdistributiond" 2>/dev/null || true
rm -rf build/ui-tests.xcresult
xcodebuild -workspace EnviousWispr.xcworkspace -scheme EnviousWispr \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath .derivedData \
  -resultBundlePath build/ui-tests.xcresult -parallel-testing-enabled NO test
