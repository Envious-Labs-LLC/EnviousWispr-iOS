#!/bin/bash
# Runs the package tests that need iOS: all of the typing keyboard's, and those of the hidden page
# the keyboard records in, on a simulator of their own, which is deleted afterwards. Results land in
# build/keyboard-kit-tests.xcresult and build/recorder-tests.xcresult.
# Usage: test-keyboard-kit.sh [model]
#        test-keyboard-kit.sh --on-mac
# --on-mac is what GitHub runs, where starting a simulator takes too long: the typing keyboard's
# tests built as an iPhone app for the Mac. It leaves out what needs the simulator, one test of how
# an emoji is drawn and the recording page's tests, which run without it before a merge.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
root=$PWD
run() {
  local package=$1
  shift
  (cd "Packages/$package" && xcodebuild -scheme "$package" -destination "$destination" \
    -derivedDataPath "$root/.derivedData-kit" -parallel-testing-enabled NO "$@")
}
rm -rf build/keyboard-kit-tests.xcresult build/recorder-tests.xcresult
if [[ ${1:-} == --on-mac ]]; then
  destination="platform=macOS,variant=Mac Catalyst"
  # Optimized, or GitHub's Macs take over 3 minutes to run these tests.
  run EnviousWisprKeyboardKit -resultBundlePath "$root/build/keyboard-kit-tests.xcresult" \
    -skip-testing:EnviousWisprKeyboardKitTests/EmojiSuggesterTests/testAnEmojiCellDrawsItsEmojiWhereALabelDid \
    SWIFT_OPTIMIZATION_LEVEL=-O ENABLE_TESTABILITY=YES test
  exit
fi
model="${1:-iPhone 17}"
device=$(scripts/new-simulator.sh "EnviousWispr kit tests" "$model")
trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
echo "== $model ($device)"
destination="platform=iOS Simulator,id=$device"
# Built before the simulator starts, so that a small Mac does not do both at once.
run EnviousWisprKeyboardKit build-for-testing
run EnviousWisprDictation build-for-testing
scripts/boot-simulator.sh "$device"
run EnviousWisprKeyboardKit -resultBundlePath "$root/build/keyboard-kit-tests.xcresult" \
  test-without-building
run EnviousWisprDictation -resultBundlePath "$root/build/recorder-tests.xcresult" \
  -only-testing:EnviousWisprDictationTests/WebMicrophoneTests test-without-building
