#!/bin/bash
# Builds the app and keyboard and runs the UI tests on a simulator of their own, so the
# setup steps are always tested from a clean iPhone. Results land in build/ui-tests.xcresult.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
model="${1:-iPhone 17}"
device=$(scripts/new-simulator.sh "EnviousWispr UI tests" "$model")
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
echo "== $model ($device)"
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
