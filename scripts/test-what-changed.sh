#!/bin/bash
# Checks what-changed.sh against sample changes. CI runs it before it trusts the answer.
set -euo pipefail
cd "$(dirname "$0")/.."
failed=0

# expect <checks that run> <changed file>...
expect() {
  local want=$1 got
  shift
  got=$(for file in "$@"; do echo "$file"; done | scripts/what-changed.sh |
    sed -nE 's/^(shared|keys|app)=true$/\1/p' | tr '\n' ' ')
  if [[ ${got% } != "$want" ]]; then
    echo "error: $* should run '$want', not '${got% }'" >&2
    failed=1
  fi
}

all="shared keys app"
expect "$all"
expect "" README.md SECURITY.md LICENSE .gitignore docs/ported-from-mac.md assets/app-icon/AppIcon.svg
expect "" scripts/archive.sh scripts/test-archive.sh scripts/export-archive.sh
expect "" workers/tester-dictations/src/index.js
expect "" .github/pull_request_template.md .github/CODEOWNERS
expect "shared" .swift-format
expect "app" THIRD_PARTY_NOTICES.md
expect "app" mise.toml
for file in App/Sources/RootView.swift Keyboard/Resources/a.strings Widgets/Shared/a.swift \
  Shared/Palette.swift Tester/DeviceID.swift Tester/EnviousWisprTester/Package.swift \
  UITests/EndToEndTests.swift Project.swift Tuist.swift; do
  expect "shared app" "$file"
done
expect "shared" Packages/EnviousWisprCore/Tests/EnviousWisprCoreTests/a.swift
expect "shared keys" Packages/EnviousWisprDictation/Tests/EnviousWisprDictationTests/a.swift
expect "shared keys" Packages/EnviousWisprKeyboardKit/Tests/EnviousWisprKeyboardKitTests/a.swift
for package in Core Dictation KeyboardKit; do
  expect "$all" "Packages/EnviousWispr$package/Sources/EnviousWispr$package/a.swift"
  expect "$all" "Packages/EnviousWispr$package/Package.swift"
done
# Anything no line names, the checks' own files included.
for file in Packages/New/Tests/a.swift scripts/what-changed.sh .github/workflows/ci.yml \
  scripts/githooks/pre-push scripts/githooks/install.sh scripts/ci/check-hygiene.sh \
  scripts/ci/check-test-waits.py \
  workers/new/a.js New.swift README.md.swift docsnew/a.md assets; do
  expect "$all" "$file"
done
expect "$all" .github/pull_request_template.md .github/workflows/ci.yml
expect "shared app" README.md App/Sources/RootView.swift docs/README.md
expect "$all" README.md New.swift

# The last name counts without a line break after it.
if ! grep -qx 'keys=true' <<<"$(printf 'README.md\nNew.swift' | scripts/what-changed.sh)"; then
  echo "error: the last file was not read" >&2
  failed=1
fi

# A build that starts to read a file of the first line would slip through unchecked.
if grep -nE '"(\./)?(docs|assets)/|"(\./)?(README\.md|SECURITY\.md|LICENSE|\.gitignore)"|"(\./)?\.github/(pull_request_template\.md|CODEOWNERS)"' \
  Project.swift Packages/*/Package.swift Tester/*/Package.swift; then
  echo "error: a build reads a file that what-changed.sh says no check reads" >&2
  failed=1
fi

((failed == 0)) || exit 1
echo "what-changed.sh: all cases passed"
