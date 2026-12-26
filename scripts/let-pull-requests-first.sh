#!/bin/bash
# Returns once no pull request is waiting for a Mac, and after an hour at most. Only the run of
# `main` calls it: nothing waits for that answer, and GitHub gives only a few Macs at a time.
# Needs GH_TOKEN and GITHUB_REPOSITORY. A question GitHub does not answer counts as nobody waiting.
set -euo pipefail
waiting() {
  local status runs run
  for status in queued in_progress; do
    runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs?event=pull_request&status=$status&per_page=100" \
      --jq '.workflow_runs[].id') || continue
    for run in $runs; do
      jobs=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run/jobs" \
        --jq '.jobs[] | select(.status == "queued" and (.labels | index("xcode-27"))) | .name') || continue
      [[ -z $jobs ]] || echo "$jobs"
    done
  done
}
for ((minutes = 0; minutes < 60; minutes++)); do
  jobs=$(waiting)
  [[ -n $jobs ]] || break
  echo "Pull requests wait for a Mac for $(wc -l <<<"$jobs" | tr -d ' ') checks. Looking again in a minute."
  sleep 60
done
echo "== Let pull requests go first for $minutes minutes"
