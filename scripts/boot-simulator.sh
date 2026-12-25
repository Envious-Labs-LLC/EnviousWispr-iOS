#!/bin/bash
# Starts a simulator and returns once it is ready for tests. Usage: boot-simulator.sh <id>
set -euo pipefail
source "$(dirname "$0")/xcode-env.sh"
device=$1
xcrun simctl bootstatus "$device" -b >/dev/null
# On a new simulator the first service always quits ("Simulator is not supported"), and Settings
# waits for it forever before it opens an app's page. Without the service Settings moves on.
# The others draw wallpapers and widgets, which takes a third of all the work a new simulator does
# in its first minute.
for service in managedappdistributiond PosterBoard contacts.postersyncd amsengagementd \
  healthappd newsd weatherd; do
  xcrun simctl spawn "$device" launchctl bootout \
    "user/$(id -u)/com.apple.$service" 2>/dev/null || true
done
# A new simulator says it is ready while it is still busy setting itself up, and then an app can
# take minutes to start, longer than a test may wait. It is ready once an app starts quickly.
for _ in {1..20}; do
  start=$SECONDS
  if xcrun simctl launch --terminate-running-process "$device" com.apple.Preferences >/dev/null; then
    echo "== Settings started in $((SECONDS - start)) s"
    ((SECONDS - start >= 5)) || break
  fi
done
xcrun simctl terminate "$device" com.apple.Preferences || true
