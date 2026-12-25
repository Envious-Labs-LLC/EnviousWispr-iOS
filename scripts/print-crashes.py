#!/usr/bin/env python3
"""Prints why our app, keyboard or widgets crashed, from the reports macOS keeps.

Usage: print-crashes.py <seconds since 1970> [prefix of the bundle ID]
"""
import glob
import json
import os
import sys

since = float(sys.argv[1])
prefix = sys.argv[2] if len(sys.argv) > 2 else "com.enviouswispr.ios"
folder = os.path.expanduser("~/Library/Logs/DiagnosticReports")

for path in sorted(glob.glob(f"{folder}/**/*.ips", recursive=True), key=os.path.getmtime):
    if os.path.getmtime(path) < since:
        continue
    try:
        with open(path, encoding="utf-8") as file:
            report = json.loads(file.read().partition("\n")[2])
    except (OSError, ValueError):
        continue
    if not report.get("bundleInfo", {}).get("CFBundleIdentifier", "").startswith(prefix):
        continue
    images = [image.get("name", "?") for image in report.get("usedImages", [])]

    def show(title, frames):
        print(f"-- {title}")
        for frame in frames[:40]:
            place = frame.get("symbol") or hex(frame.get("imageOffset", 0))
            source = f" ({frame['sourceFile']}:{frame.get('sourceLine')})" if "sourceFile" in frame else ""
            print(f"   {images[frame['imageIndex']]}  {place[:200]}{source}")

    print(f"== {report.get('procName')} [{report.get('pid')}] crashed at {report.get('captureTime')},"
          f" started {report.get('procLaunch')}")
    for key in ("exception", "termination", "asi"):
        if key in report:
            print(f"{key}: {json.dumps(report[key])[:1000]}")
    if "lastExceptionBacktrace" in report:
        show("exception raised at", report["lastExceptionBacktrace"])
    if "faultingThread" in report:
        thread = report["threads"][report["faultingThread"]]
        show(f"crashed thread {thread.get('queue') or thread.get('name') or ''}", thread["frames"])
