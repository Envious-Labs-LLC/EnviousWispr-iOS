#!/bin/bash
# Runs the package tests that need iOS, on a simulator of their own, which is deleted afterwards:
# all of the typing keyboard's, and those of the hidden page the keyboard records in. Results land
# in build/keyboard-kit-tests.xcresult and build/recorder-tests.xcresult.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
root=$PWD
model="${1:-iPhone 17}"
device=$(scripts/new-simulator.sh "EnviousWispr kit tests" "$model")
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
echo "== $model ($device)"
run() {
  local package=$1
  shift
  (cd "Packages/$package" && xcodebuild -scheme "$package" \
    -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath "$root/.derivedData-kit" "$@")
}
# Built before the simulator starts, because GitHub's Mac is too small for both at once.
run EnviousWisprKeyboardKit build-for-testing
run EnviousWisprDictation build-for-testing
scripts/boot-simulator.sh "$device"
rm -rf build/keyboard-kit-tests.xcresult build/recorder-tests.xcresult
run EnviousWisprKeyboardKit -resultBundlePath "$root/build/keyboard-kit-tests.xcresult" \
  -parallel-testing-enabled NO test-without-building
run EnviousWisprDictation -resultBundlePath "$root/build/recorder-tests.xcresult" \
  -parallel-testing-enabled NO \
  -only-testing:EnviousWisprDictationTests/WebMicrophoneTests test-without-building
