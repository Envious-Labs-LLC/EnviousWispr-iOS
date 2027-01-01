#!/bin/bash
# Runs the shared packages' tests on this Mac. No simulator needed.
# Usage: test-packages.sh [--part <all|store|tester>]
set -euo pipefail
cd "$(dirname "$0")/.."

part=all
while (($#)); do
  case "$1" in
    --part)
      if (($# < 2)); then
        echo "usage: test-packages.sh [--part <all|store|tester>]" >&2
        exit 2
      fi
      part=$2
      shift 2
      ;;
    *)
      echo "usage: test-packages.sh [--part <all|store|tester>]" >&2
      exit 2
      ;;
  esac
done

case "$part" in
  all | store | tester) ;;
  *)
    echo "usage: test-packages.sh [--part <all|store|tester>]" >&2
    exit 2
    ;;
esac

store_packages=(
  Packages/EnviousWisprCore/
  Packages/EnviousWisprDictation/
  Packages/EnviousWisprEG1/
)
tester_packages=(
  Packages/EnviousWisprModels/
)

# Ensure every Packages/*/ directory (except UIKit-only EnviousWisprKeyboardKit) is assigned
# to store or tester exactly once so a new package never silently skips CI.
for package in Packages/*/; do
  # The typing keyboard needs UIKit: scripts/test-keyboard-kit.sh.
  [[ $package == Packages/EnviousWisprKeyboardKit/ ]] && continue
  matches=0
  for assigned in "${store_packages[@]}" "${tester_packages[@]}"; do
    [[ $assigned == "$package" ]] && matches=$((matches + 1))
  done
  if ((matches != 1)); then
    echo "error: $package must be assigned to exactly one of store or tester (found $matches)" >&2
    exit 1
  fi
done

source scripts/xcode-env.sh
scripts/build-mnn.sh macos

run_store() {
  for package in "${store_packages[@]}"; do
    echo "== $package"
    # One build folder for all, so that what they share is built once.
    xcrun swift test --package-path "$package" --scratch-path .build/packages
  done
  echo "== Tester/EnviousWisprCrashes"
  xcrun swift test --package-path Tester/EnviousWisprCrashes --scratch-path .build/packages-crashes
}

run_tester() {
  for package in "${tester_packages[@]}"; do
    echo "== $package"
    xcrun swift test --package-path "$package" --scratch-path .build/packages
  done
  # A tester build has code that no other build has. Its own build folder: a shared one would keep
  # what it built without the flag.
  for package in Packages/{EnviousWisprDictation,EnviousWisprEG1} Tester/EnviousWisprTester; do
    echo "== $package, as a tester build"
    TUIST_TESTER=1 xcrun swift test --package-path "$package" --scratch-path .build/packages-tester
  done
}

case "$part" in
  store) run_store ;;
  tester) run_tester ;;
  all)
    run_store
    run_tester
    ;;
esac
