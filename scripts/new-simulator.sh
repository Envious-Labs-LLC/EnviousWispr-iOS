#!/bin/bash
# Makes a simulator that has never seen the app, and prints its id. Usage: new-simulator.sh <name> <model>
#
# A new simulator spends most of a minute on its first start, and iOS's PosterBoard has crashed
# there. So one simulator of each model is started once and kept, shut down, and each run gets a
# copy of it, which starts in seconds. CI begins with a new Mac every time, so it gains nothing.
set -euo pipefail
source "$(dirname "$0")/xcode-env.sh"
name=$1
model=$2
runtime=$(xcrun simctl list runtimes -j | python3 -I -c '
import json, sys
model = sys.argv[1]
fits = [r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and r["platform"] == "iOS"
        and any(d["name"] == model for d in r["supportedDeviceTypes"])]
if not fits: sys.exit(f"error: no installed iOS runtime supports {model}")
print(max(fits, key=lambda r: [int(n) for n in r["version"].split(".")])["identifier"])' "$model")
if [[ -n ${CI:-} ]]; then
  exec xcrun simctl create "$name" "$model" "$runtime"
fi

original="EnviousWispr original, $model"
# Only one that finished its first start has this name.
id=$(xcrun simctl list devices -j | python3 -I -c '
import json, sys
runtime, name = sys.argv[1:]
print(next((d["udid"] for d in json.load(sys.stdin)["devices"].get(runtime, [])
            if d["name"] == name and d["isAvailable"]), ""))' "$runtime" "$original")
if [[ -z $id ]]; then
  echo "Starting a new $model for the first time, once" >&2
  id=$(xcrun simctl create "EnviousWispr being prepared" "$model" "$runtime")
  trap 'xcrun simctl shutdown "$id" 2>/dev/null || true; xcrun simctl delete "$id"' EXIT
  xcrun simctl bootstatus "$id" -b >&2
  xcrun simctl shutdown "$id"
  xcrun simctl rename "$id" "$original"
  trap - EXIT
fi
xcrun simctl clone "$id" "$name"
