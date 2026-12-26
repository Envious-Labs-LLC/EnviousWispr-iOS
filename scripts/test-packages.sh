#!/bin/bash
# Runs the shared packages' tests on this Mac. No simulator needed.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
scripts/build-mnn.sh macos
for package in Packages/*/; do
  # The typing keyboard needs UIKit, so it runs in a simulator: scripts/test-keyboard-kit.sh.
  [[ $package == Packages/EnviousWisprKeyboardKit/ ]] && continue
  echo "== $package"
  xcrun swift test --package-path "$package"
done
