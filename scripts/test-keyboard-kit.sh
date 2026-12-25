#!/bin/bash
# Runs the typing keyboard package's tests on a simulator of their own, which is deleted
# afterwards. Results land in build/keyboard-kit-tests.xcresult.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
root=$PWD
model="${1:-iPhone 17}"
device=$(scripts/new-simulator.sh "EnviousWispr kit tests" "$model")
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
echo "== $model ($device)"
run() {
  (cd Packages/EnviousWisprKeyboardKit && xcodebuild -scheme EnviousWisprKeyboardKit \
    -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath "$root/.derivedData-kit" "$@")
}
# Built before the simulator starts, because GitHub's Mac is too small for both at once.
run build-for-testing
scripts/boot-simulator.sh "$device"
rm -rf build/keyboard-kit-tests.xcresult
run -resultBundlePath "$root/build/keyboard-kit-tests.xcresult" -parallel-testing-enabled NO \
  test-without-building
