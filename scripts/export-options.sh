#!/bin/bash
# Writes the export options for an archive, by what the archive itself is. A tester build gets the
# setting that makes Apple keep it from the App Store and from testers outside our team.
# Usage: scripts/export-options.sh <path/to/EnviousWispr.xcarchive> <options.plist>
set -euo pipefail
(($# == 2)) || { echo "usage: $0 <path/to/EnviousWispr.xcarchive> <options.plist>" >&2; exit 2; }
python3 - "$1" "$2" <<'PY'
import os
import plistlib
import sys

archive, out = sys.argv[1:]
app = os.path.join(archive, "Products", "Applications", "EnviousWispr.app")
is_tester = False
for bundle in (app, os.path.join(app, "PlugIns", "EnviousWisprKeyboard.appex")):
    with open(os.path.join(bundle, "Info.plist"), "rb") as f:
        info = plistlib.load(f)
    with open(os.path.join(bundle, info["CFBundleExecutable"]), "rb") as f:
        code = f.read()
    # Any sign is enough: a doubtful archive must not reach the App Store.
    is_tester |= "TesterKey" in info or "TesterReportsURL" in info or b"TesterOutbox" in code
options = {
    "method": "app-store-connect",
    "teamID": "9UT54V24XG",
    "signingStyle": "automatic",
    "uploadSymbols": True,
    "manageAppVersionAndBuildNumber": False,
    "testFlightInternalTestingOnly": is_tester,
}
with open(out, "wb") as f:
    plistlib.dump(options, f)
print(f"{'tester' if is_tester else 'App Store'} archive: wrote {out}")
PY
