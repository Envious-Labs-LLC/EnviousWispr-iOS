#!/bin/bash
# Builds the app and keyboard and runs the UI tests on a simulator of their own, so the
# setup steps are always tested from a clean iPhone. Results land in build/ui-tests.xcresult.
# Usage: test-app.sh [model] [xcodebuild options, such as -only-testing:...]
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
model="${1:-iPhone 17}"
device=$(scripts/new-simulator.sh "EnviousWispr UI tests" "$model")
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
echo "== $model ($device)"
tuist generate --no-open
run() {
  xcodebuild -workspace EnviousWispr.xcworkspace -scheme EnviousWispr \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath .derivedData "$@"
}
# Built before the simulator starts, because GitHub's Mac is too small for both at once.
run build-for-testing
xcrun simctl bootstatus "$device" -b >/dev/null
# On a new simulator the first service always quits ("Simulator is not supported"), and Settings
# waits for it forever before it opens an app's page. Without the service Settings moves on.
# The others draw wallpapers and widgets, which takes a third of all the work a new simulator does
# in its first minute.
for service in managedappdistributiond PosterBoard contacts.postersyncd amsengagementd \
  healthappd newsd weatherd; do
  xcrun simctl spawn "$device" launchctl bootout \
    "user/$(id -u)/com.apple.$service" 2>/dev/null || true
done
# A new simulator says it is ready while it is still busy setting itself up, and then an app can
# take minutes to start, longer than a test may wait. It is ready once an app starts quickly.
for _ in {1..20}; do
  start=$SECONDS
  if xcrun simctl launch --terminate-running-process "$device" com.apple.Preferences >/dev/null; then
    echo "== Settings started in $((SECONDS - start)) s"
    ((SECONDS - start >= 5)) || break
  fi
done
xcrun simctl terminate "$device" com.apple.Preferences || true
rm -rf build/ui-tests.xcresult
if ! run -resultBundlePath build/ui-tests.xcresult -parallel-testing-enabled NO "${@:2}" \
  test-without-building; then
  echo "== What the iPhone noted about the keyboard"
  xcrun simctl spawn "$device" log show --last 1h --style compact --predicate \
    '(process == "EnviousWisprKeyboard" OR eventMessage CONTAINS "enviouswispr.ios.keyboard")
      AND (messageType == error OR messageType == fault)' | tail -300 | cut -c1-400 || true
  exit 1
fi
