#!/bin/bash
# Builds the app and keyboard and runs the UI tests on a simulator of their own, so the
# setup steps are always tested from a clean iPhone. Results land in build/ui-tests.xcresult.
# Usage: test-app.sh [model] [xcodebuild options, such as -only-testing:...]
#
# CI shares the work between two Macs, so that the answer comes sooner:
#   UI_TESTS=keyboard  only the accessibility and keyboard tests
#   UI_TESTS=others    every other test class, also a new one
#   KEYBOARD_KIT=1     also the tests of test-keyboard-kit.sh, on the same simulator
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
# The accessibility tests go with the keyboard tests, which set the keyboard up in Settings.
# Classes run in name order, so the first keyboard test does not meet a simulator that has run
# nothing yet.
pick=""
case ${UI_TESTS:-all} in
  all) ;;
  keyboard) pick=-only-testing ;;
  others) pick=-skip-testing ;;
  *) echo "error: UI_TESTS is '$UI_TESTS', not 'keyboard' or 'others'" >&2 && exit 2 ;;
esac
selection=()
if [[ -n $pick ]]; then
  for class in AccessibilityTests KeyboardTests; do
    selection+=("$pick:EnviousWisprUITests/$class")
  done
fi
model="${1:-iPhone 17}"
device=$(scripts/new-simulator.sh "EnviousWispr UI tests" "$model")
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
echo "== $model ($device)"
scripts/build-mnn.sh simulator
tuist generate --no-open
run() {
  xcodebuild -workspace EnviousWispr.xcworkspace -scheme EnviousWispr \
    -destination "platform=iOS Simulator,id=$device" -derivedDataPath .derivedData "$@"
}
# Built before the simulator starts, because GitHub's Mac is too small for both at once.
run build-for-testing
[[ -z ${KEYBOARD_KIT:-} ]] || scripts/test-keyboard-kit.sh build "$device"
scripts/boot-simulator.sh "$device"
rm -rf build/ui-tests.xcresult
started=$(date +%s)
failed=0
if ! run -resultBundlePath build/ui-tests.xcresult -parallel-testing-enabled NO \
  ${selection[@]+"${selection[@]}"} "${@:2}" test-without-building; then
  failed=1
  scripts/print-crashes.py "$started" || true
  echo "== When the app's fields were typed in and the keyboard came and went"
  xcrun simctl spawn "$device" log show --last 1h --style compact \
    --predicate 'subsystem == "ew.focus"' | cut -c1-2500 || true
  echo "== What the iPhone noted about the keyboard"
  xcrun simctl spawn "$device" log show --last 1h --style compact --predicate \
    '(process == "EnviousWisprKeyboard" OR eventMessage CONTAINS "enviouswispr.ios.keyboard")
      AND (messageType == error OR messageType == fault)' | tail -300 | cut -c1-400 || true
fi
# Also after a failure above, so that one run of CI tells about both.
[[ -z ${KEYBOARD_KIT:-} ]] || scripts/test-keyboard-kit.sh test "$device" || failed=1
exit "$failed"
