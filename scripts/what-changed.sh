#!/bin/bash
# Reads the files a change touches, one per line, and says which CI checks they can affect, as
# lines for $GITHUB_OUTPUT. A check is skipped only when no file can affect it: a file that no
# line below names runs every check, and so does no file at all.
set -euo pipefail
shared=false keys=false app=false
files=()
while IFS= read -r file || [[ -n $file ]]; do
  files+=("$file")
  case $file in
    # No check reads these. test-what-changed.sh fails if a build starts to.
    README.md | SECURITY.md | LICENSE | .gitignore | docs/* | assets/* | scripts/archive.sh | scripts/test-archive.sh | scripts/export-archive.sh | .github/pull_request_template.md | .github/CODEOWNERS) ;;
    # Its tests run on every change.
    workers/tester-dictations/*) ;;
    .swift-format) shared=true ;;
    # Bundled into the app, or chooses the tool that builds it.
    THIRD_PARTY_NOTICES.md | mise.toml) app=true ;;
    App/* | Keyboard/* | Widgets/* | Shared/* | Tester/* | UITests/* | Project.swift | Tuist.swift)
      shared=true app=true
      ;;
    Packages/EnviousWisprCore/Tests/*) shared=true ;;
    # scripts/test-keyboard-kit.sh runs tests of both these packages in the Simulator.
    Packages/EnviousWisprDictation/Tests/* | Packages/EnviousWisprKeyboardKit/Tests/*)
      shared=true keys=true
      ;;
    *) shared=true keys=true app=true ;;
  esac
done
count=${#files[@]}
# The names, so that a check that did not run can say why.
echo "files<<END_OF_FILES"
if ((count)); then
  printf -- '- %s\n' "${files[@]:0:50}"
  ((count <= 50)) || echo "- and $((count - 50)) more"
else
  shared=true keys=true app=true
fi
echo "END_OF_FILES"
printf 'shared=%s\nkeys=%s\napp=%s\n' "$shared" "$keys" "$app"
