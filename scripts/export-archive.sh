#!/bin/bash
# Exports a signed archive as an .ipa: the one way an archive of either kind leaves this Mac. It
# reads the kind from the archive itself, and locks a tester build, so that Apple keeps it from the
# App Store and from testers outside our team. <options.plist> says only how to sign.
# Usage: scripts/export-archive.sh <signed.xcarchive> <options.plist> <new folder>
set -euo pipefail
[ $# = 3 ] || { echo "usage: $0 <signed.xcarchive> <options.plist> <new folder>" >&2; exit 2; }
[ ! -e "$3" ] || { echo "error: $3 already exists" >&2; exit 2; }
mkdir -p "$3"
options="$3/ExportOptions.plist"
python3 - "$1" "$2" "$options" <<'PY'
import os
import plistlib
import sys

archive, given, out = sys.argv[1:]
app = os.path.join(archive, "Products", "Applications", "EnviousWispr.app")
is_tester = False
for bundle in (app, os.path.join(app, "PlugIns", "EnviousWisprKeyboard.appex")):
    with open(os.path.join(bundle, "Info.plist"), "rb") as f:
        info = plistlib.load(f)
    with open(os.path.join(bundle, info["CFBundleExecutable"]), "rb") as f:
        code = f.read()
    # Any sign is enough: a doubtful archive must not reach the App Store.
    is_tester |= "TesterKey" in info or "TesterReportsURL" in info or b"TesterOutbox" in code or b"SentrySDK" in code
with open(given, "rb") as f:
    options = plistlib.load(f)
options["testFlightInternalTestingOnly"] = is_tester
with open(out, "wb") as f:
    plistlib.dump(options, f)
print("a TESTER build, for our own testers only" if is_tester else "an App Store build")
PY
# Apple's rsync starts a second "rsync" from PATH, and Homebrew's does not know its options.
PATH=/usr/bin:/bin:/usr/sbin:/sbin xcodebuild -exportArchive -archivePath "$1" -exportPath "$3" \
  -exportOptionsPlist "$options"
