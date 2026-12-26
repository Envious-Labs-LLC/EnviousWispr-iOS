#!/bin/bash
# Runs the package tests that need iOS, on a simulator of their own, which is deleted afterwards:
# all of the typing keyboard's, and those of the hidden page the keyboard records in. Results land
# in build/keyboard-kit-tests.xcresult and build/recorder-tests.xcresult.
# Usage: test-keyboard-kit.sh [model]
#        test-keyboard-kit.sh build|test <simulator id>   (one half, on the caller's simulator)
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
root=$PWD
case ${1:-} in
  build | test)
    step=$1
    device=${2:?"usage: test-keyboard-kit.sh $1 <simulator id>"}
    ;;
  *)
    step=all
    model="${1:-iPhone 17}"
    device=$(scripts/new-simulator.sh "EnviousWispr kit tests" "$model")
    trap 'xcrun simctl shutdown "$device" 2>/dev/null || true; xcrun simctl delete "$device"' EXIT
    echo "== $model ($device)"
    ;;
esac
run() {
  local package=$1
  shift
  (cd "Packages/$package" && xcodebuild -scheme "$package" \
    -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath "$root/.derivedData-kit" "$@")
}
# Built before the simulator starts, because GitHub's Mac is too small for both at once.
if [[ $step != test ]]; then
  run EnviousWisprKeyboardKit build-for-testing
  run EnviousWisprDictation build-for-testing
fi
[[ $step != all ]] || scripts/boot-simulator.sh "$device"
if [[ $step != build ]]; then
  rm -rf build/keyboard-kit-tests.xcresult build/recorder-tests.xcresult
  run EnviousWisprKeyboardKit -resultBundlePath "$root/build/keyboard-kit-tests.xcresult" \
    -parallel-testing-enabled NO test-without-building
  run EnviousWisprDictation -resultBundlePath "$root/build/recorder-tests.xcresult" \
    -parallel-testing-enabled NO \
    -only-testing:EnviousWisprDictationTests/WebMicrophoneTests test-without-building
fi
