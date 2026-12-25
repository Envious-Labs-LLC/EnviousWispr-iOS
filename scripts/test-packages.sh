#!/bin/bash
# Runs every shared package's tests on this Mac. No simulator needed.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
for package in Packages/*/; do
  echo "== $package"
  xcrun swift test --package-path "$package"
done
