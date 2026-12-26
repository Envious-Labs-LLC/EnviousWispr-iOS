#!/bin/bash
# Runs the shared packages' tests on this Mac. No simulator needed.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
scripts/build-mnn.sh macos
for package in Packages/*/; do
  # The typing keyboard needs UIKit: scripts/test-keyboard-kit.sh.
  [[ $package == Packages/EnviousWisprKeyboardKit/ ]] && continue
  echo "== $package"
  # One build folder for all, so that what they share is built once.
  xcrun swift test --package-path "$package" --scratch-path .build/packages
done
