#!/bin/bash
# Builds and verifies a Release real-iPhone (iphoneos, arm64) .xcarchive for EnviousWispr,
# including device MNN.framework and dwarf-with-dsym dSYMs.
#
# Signing modes:
#   Default (ARCHIVE_SIGN=0): builds unsigned (CODE_SIGNING_ALLOWED=NO).
#   Signed  (ARCHIVE_SIGN=1 or --sign): 1-setting switch for company team 9UT54V24XG
#     (DEVELOPMENT_TEAM=9UT54V24XG CODE_SIGN_STYLE=Automatic CODE_SIGNING_ALLOWED=YES
#     CODE_SIGNING_REQUIRED=YES + -allowProvisioningUpdates unless ALLOW_PROVISIONING_UPDATES=0).
#   NOTE: Signed mode is untested until distribution certificates exist in the Keychain.
#
# Usage:
#   scripts/archive.sh [options]
#   scripts/archive.sh --verify-only <path/to/EnviousWispr.xcarchive> [options]
set -euo pipefail

caller_pwd="$PWD"
script_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"

abs_from_caller() {
  python3 -c 'import os, sys; print(os.path.abspath(os.path.join(sys.argv[1], sys.argv[2])))' "$caller_pwd" "$1"
}

usage() {
  cat <<'EOF'
Usage: scripts/archive.sh [options]

Build options:
  --sign                        Enable automatic signing for team 9UT54V24XG (same as ARCHIVE_SIGN=1).
                                Note: signed mode is untested until distribution certificates exist.
  --tester                      Build for our testers: with the code that sends us what they dictate.
                                Needs TUIST_TESTER_URL, TUIST_TESTER_KEY and TUIST_TESTER_CRASHES_URL.
                                The build number is N.1.
                                With --verify-only: the archive must be such a build.
  --build N                     Set CURRENT_PROJECT_VERSION across App, Keyboard, and Widgets.
                                Default in live build mode: non-shallow commit count on main.
  --output <path>               Destination .xcarchive path (default: build/EnviousWispr-<YYYYMMDD-HHMMSS>.xcarchive).
                                Fails before building if <path> already exists.
  --git-commit <sha>            Override recorded git commit SHA in reports (useful for snapshot builds without .git).
  --git-branch <branch>         Override recorded git branch in reports (useful for snapshot builds without .git).
  --git-status <clean|dirty>    Override recorded git clean/dirty status in reports (useful for snapshot builds without .git).
  --fetch                       Pass --fetch to scripts/build-mnn.sh when MNN source is not cached locally.

Verification options:
  --verify-only <path>          Run R2 gates (G1-G10) and R3 size report on an existing .xcarchive
                                without running tuist or xcodebuild.
  --signed                      Force strict signed verification during --verify-only.
  --entitlements-app <plist>    App entitlements plist for unsigned --verify-only (G8).
  --entitlements-keyboard <pl>  Keyboard entitlements plist for unsigned --verify-only (G8).
  --entitlements-widgets <pl>   Widgets entitlements plist for unsigned --verify-only (G8).
  -h, --help                    Show this help text.

Environment variables:
  ARCHIVE_SIGN=0|1              1-setting signing switch (default: 0).
  ALLOW_PROVISIONING_UPDATES=0|1 Pass -allowProvisioningUpdates in signed mode (default: 1).
  DERIVED_DATA_PATH             DerivedData directory for archive builds (default: .derivedData-archive,
                                or .derivedData-archive-tester). Never one for both kinds: a shared
                                one keeps what it built for the other.
EOF
}

# The address of a Sentry project (its DSN). With any other, Sentry stays off without a word.
export CRASHES_URL_PATTERN='^https://[^/@]+@[^/@]+/[0-9]+$'

archive_sign="${ARCHIVE_SIGN:-0}"
allow_provisioning_updates="${ALLOW_PROVISIONING_UPDATES:-1}"
verify_signed=0
kind=store
build_number_arg=""
archive_path_arg="${ARCHIVE_PATH:-}"
verify_only_path=""
entitlements_app_arg=""
entitlements_keyboard_arg=""
entitlements_widgets_arg=""
git_commit_arg=""
git_branch_arg=""
git_status_arg=""
fetch_mnn=false

require_nonempty_arg() {
  if [ -z "$2" ]; then
    echo "error: $1 requires a non-empty value" >&2
    exit 2
  fi
}

while (($# > 0)); do
  case "$1" in
    --sign)
      archive_sign=1
      shift
      ;;
    --tester)
      kind=tester
      shift
      ;;
    --signed)
      verify_signed=1
      shift
      ;;
    --build)
      (($# >= 2)) || { echo "error: --build requires an integer argument" >&2; exit 2; }
      require_nonempty_arg "--build" "$2"
      build_number_arg="$2"
      shift 2
      ;;
    --build=*)
      build_number_arg="${1#--build=}"
      require_nonempty_arg "--build" "$build_number_arg"
      shift
      ;;
    --output)
      (($# >= 2)) || { echo "error: --output requires a path" >&2; exit 2; }
      require_nonempty_arg "--output" "$2"
      archive_path_arg="$2"
      shift 2
      ;;
    --output=*)
      archive_path_arg="${1#--output=}"
      require_nonempty_arg "--output" "$archive_path_arg"
      shift
      ;;
    --verify-only)
      (($# >= 2)) || { echo "error: --verify-only requires a path to an .xcarchive" >&2; exit 2; }
      require_nonempty_arg "--verify-only" "$2"
      verify_only_path="$2"
      shift 2
      ;;
    --verify-only=*)
      verify_only_path="${1#--verify-only=}"
      require_nonempty_arg "--verify-only" "$verify_only_path"
      shift
      ;;
    --entitlements-app)
      (($# >= 2)) || { echo "error: --entitlements-app requires a plist path" >&2; exit 2; }
      require_nonempty_arg "--entitlements-app" "$2"
      entitlements_app_arg="$2"
      shift 2
      ;;
    --entitlements-app=*)
      entitlements_app_arg="${1#--entitlements-app=}"
      require_nonempty_arg "--entitlements-app" "$entitlements_app_arg"
      shift
      ;;
    --entitlements-keyboard)
      (($# >= 2)) || { echo "error: --entitlements-keyboard requires a plist path" >&2; exit 2; }
      require_nonempty_arg "--entitlements-keyboard" "$2"
      entitlements_keyboard_arg="$2"
      shift 2
      ;;
    --entitlements-keyboard=*)
      entitlements_keyboard_arg="${1#--entitlements-keyboard=}"
      require_nonempty_arg "--entitlements-keyboard" "$entitlements_keyboard_arg"
      shift
      ;;
    --entitlements-widgets)
      (($# >= 2)) || { echo "error: --entitlements-widgets requires a plist path" >&2; exit 2; }
      require_nonempty_arg "--entitlements-widgets" "$2"
      entitlements_widgets_arg="$2"
      shift 2
      ;;
    --entitlements-widgets=*)
      entitlements_widgets_arg="${1#--entitlements-widgets=}"
      require_nonempty_arg "--entitlements-widgets" "$entitlements_widgets_arg"
      shift
      ;;
    --git-commit)
      (($# >= 2)) || { echo "error: --git-commit requires a commit SHA" >&2; exit 2; }
      require_nonempty_arg "--git-commit" "$2"
      git_commit_arg="$2"
      shift 2
      ;;
    --git-commit=*)
      git_commit_arg="${1#--git-commit=}"
      require_nonempty_arg "--git-commit" "$git_commit_arg"
      shift
      ;;
    --git-branch)
      (($# >= 2)) || { echo "error: --git-branch requires a branch name" >&2; exit 2; }
      require_nonempty_arg "--git-branch" "$2"
      git_branch_arg="$2"
      shift 2
      ;;
    --git-branch=*)
      git_branch_arg="${1#--git-branch=}"
      require_nonempty_arg "--git-branch" "$git_branch_arg"
      shift
      ;;
    --git-status)
      (($# >= 2)) || { echo "error: --git-status requires 'clean' or 'dirty'" >&2; exit 2; }
      require_nonempty_arg "--git-status" "$2"
      git_status_arg="$2"
      shift 2
      ;;
    --git-status=*)
      git_status_arg="${1#--git-status=}"
      require_nonempty_arg "--git-status" "$git_status_arg"
      shift
      ;;
    --fetch)
      fetch_mnn=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

case "$archive_sign" in
  0|1) ;;
  *)
    echo "error: ARCHIVE_SIGN must be 0 or 1 (got '$archive_sign')" >&2
    exit 2
    ;;
esac

if [ -n "$build_number_arg" ] && ! [[ "$build_number_arg" =~ ^[1-9][0-9]*$ ]]; then
  echo "error: --build must be a positive integer (got '$build_number_arg')" >&2
  exit 2
fi

if [ -n "$git_status_arg" ] && [ "$git_status_arg" != "clean" ] && [ "$git_status_arg" != "dirty" ]; then
  echo "error: --git-status must be 'clean' or 'dirty' (got '$git_status_arg')" >&2
  exit 2
fi

if [ -n "$entitlements_app_arg" ]; then
  entitlements_app_arg="$(abs_from_caller "$entitlements_app_arg")"
fi
if [ -n "$entitlements_keyboard_arg" ]; then
  entitlements_keyboard_arg="$(abs_from_caller "$entitlements_keyboard_arg")"
fi
if [ -n "$entitlements_widgets_arg" ]; then
  entitlements_widgets_arg="$(abs_from_caller "$entitlements_widgets_arg")"
fi

if [ -n "$verify_only_path" ]; then
  archive_path="$(abs_from_caller "$verify_only_path")"
else
  if [ -n "$archive_path_arg" ]; then
    archive_path="$(abs_from_caller "$archive_path_arg")"
  else
    archive_path="$repo_root/build/EnviousWispr-$(date +%Y%m%d-%H%M%S).xcarchive"
  fi
fi

cd "$repo_root"

# In --verify-only mode, locate pinned Xcode toolchain if DEVELOPER_DIR is unset without requiring xcodebuild.
pin_developer_dir_if_present() {
  local pinned="$HOME/Developer/Toolchains.noindex/Xcode-27.2.app/Contents/Developer"
  if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "$pinned" ]; then
    export DEVELOPER_DIR="$pinned"
  fi
}

resolve_build_number() {
  if [ -n "$build_number_arg" ]; then
    echo "$build_number_arg"
    return 0
  fi

  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "error: cannot derive default build number because .git is absent; pass --build N." >&2
    exit 1
  fi

  local is_shallow
  is_shallow=$(git rev-parse --is-shallow-repository 2>/dev/null || true)
  if [ "$is_shallow" != "false" ]; then
    echo "error: cannot derive default build number from git commit count because repository is shallow. Unshallow or pass --build N." >&2
    exit 1
  fi

  local ref=""
  if git rev-parse --verify --quiet origin/main >/dev/null 2>&1; then
    ref="origin/main"
  elif git rev-parse --verify --quiet main >/dev/null 2>&1; then
    ref="main"
  elif git rev-parse --verify --quiet HEAD >/dev/null 2>&1; then
    ref="HEAD"
  else
    echo "error: cannot determine git ref (origin/main, main, or HEAD) for build number." >&2
    exit 1
  fi

  local count
  count=$(git rev-list --count "$ref" 2>/dev/null || true)
  if ! [[ "$count" =~ ^[1-9][0-9]*$ ]]; then
    echo "error: non-numeric or empty commit count '$count' from git ref '$ref'." >&2
    exit 1
  fi
  echo "$count"
}

resolve_target_entitlements() {
  local target="$1"
  local settings
  settings=$(xcodebuild -project EnviousWispr.xcodeproj -target "$target" -configuration Release -sdk iphoneos -showBuildSettings 2>/dev/null)
  local ent_path
  ent_path=$(printf '%s\n' "$settings" | awk -F ' = ' '/^[[:space:]]*CODE_SIGN_ENTITLEMENTS = / {print $2; exit}')
  local proj_dir
  proj_dir=$(printf '%s\n' "$settings" | awk -F ' = ' '/^[[:space:]]*PROJECT_DIR = / {print $2; exit}')
  if [ -z "$ent_path" ]; then
    echo "error: could not resolve CODE_SIGN_ENTITLEMENTS for target '$target'." >&2
    exit 1
  fi
  if [[ "$ent_path" != /* ]]; then
    if [ -n "$proj_dir" ]; then
      ent_path="$proj_dir/$ent_path"
    else
      ent_path="$repo_root/$ent_path"
    fi
  fi
  if [ ! -f "$ent_path" ]; then
    echo "error: resolved CODE_SIGN_ENTITLEMENTS for '$target' does not exist: $ent_path" >&2
    exit 1
  fi
  echo "$ent_path"
}

run_verification_and_report() {
  local target_archive="$1"
  local mode_label="$2"
  local strict_signed="$3"
  local expected_build="$4"
  local ent_app="$5"
  local ent_kb="$6"
  local ent_widgets="$7"
  local git_sha="$8"
  local git_branch="$9"
  local git_status="${10}"
  local archive_kind="${11}"

  local stem="${target_archive%.xcarchive}"
  local report_txt="${stem}-report.txt"
  local report_json="${stem}-size.json"

  python3 - \
    "$target_archive" \
    "$mode_label" \
    "$strict_signed" \
    "$expected_build" \
    "$ent_app" \
    "$ent_kb" \
    "$ent_widgets" \
    "$git_sha" \
    "$git_branch" \
    "$git_status" \
    "$report_txt" \
    "$report_json" \
    "$archive_kind" <<'PY'
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile

(
    archive_path,
    mode_label,
    strict_signed_s,
    expected_build,
    ent_app_path,
    ent_kb_path,
    ent_widgets_path,
    git_sha,
    git_branch,
    git_status,
    report_txt_path,
    report_json_path,
    archive_kind,
) = sys.argv[1:]

strict_signed = strict_signed_s == "1"
is_verify_only = mode_label == "verify-only"
is_tester = archive_kind == "tester"

gate_results = []
failed_gates = []


def run_cmd(cmd):
    return subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)


def fail_gate(gate_id, reason):
    msg = f"FAIL [{gate_id}]: {reason}"
    print(msg, file=sys.stderr)
    gate_results.append((gate_id, False, reason))
    if gate_id not in failed_gates:
        failed_gates.append(gate_id)


def pass_gate(gate_id, detail):
    msg = f"PASS [{gate_id}]: {detail}"
    print(msg)
    gate_results.append((gate_id, True, detail))


def load_plist(path):
    lint = run_cmd(["plutil", "-lint", "-s", path])
    if lint.returncode != 0:
        raise ValueError(f"plutil lint failed for {path}: {(lint.stderr or lint.stdout).strip()}")
    with open(path, "rb") as f:
        return plistlib.load(f)


def load_plist_bytes(data, label):
    try:
        return plistlib.loads(data)
    except Exception as exc:
        raise ValueError(f"failed to parse plist from {label}: {exc}") from exc


app_bundle = os.path.join(archive_path, "Products", "Applications", "EnviousWispr.app")
kb_bundle = os.path.join(app_bundle, "PlugIns", "EnviousWisprKeyboard.appex")
widgets_bundle = os.path.join(app_bundle, "PlugIns", "EnviousWisprWidgets.appex")
mnn_fw = os.path.join(app_bundle, "Frameworks", "MNN.framework")

app_bin = os.path.join(app_bundle, "EnviousWispr")
kb_bin = os.path.join(kb_bundle, "EnviousWisprKeyboard")
widgets_bin = os.path.join(widgets_bundle, "EnviousWisprWidgets")
mnn_bin = os.path.join(mnn_fw, "MNN")

# --- G1: Archive structure & top-level metadata ---
g1_errors = []
if not os.path.isdir(archive_path):
    g1_errors.append(f"archive directory does not exist: {archive_path}")
else:
    archive_info_path = os.path.join(archive_path, "Info.plist")
    if not os.path.isfile(archive_info_path):
        g1_errors.append("missing archive Info.plist")
    else:
        try:
            archive_info = load_plist(archive_info_path)
            app_props = archive_info.get("ApplicationProperties")
            app_rel_path = app_props.get("ApplicationPath") if isinstance(app_props, dict) else None
            if app_rel_path != "Applications/EnviousWispr.app":
                g1_errors.append(
                    f"ApplicationProperties.ApplicationPath is {app_rel_path!r}, expected 'Applications/EnviousWispr.app'"
                )
        except Exception as exc:
            g1_errors.append(str(exc))

    for label, p in [
        ("EnviousWispr.app", app_bundle),
        ("EnviousWisprKeyboard.appex", kb_bundle),
        ("EnviousWisprWidgets.appex", widgets_bundle),
        ("MNN.framework", mnn_fw),
    ]:
        if not os.path.isdir(p):
            g1_errors.append(f"missing bundle directory: {label} ({p})")

if g1_errors:
    fail_gate("G1", "; ".join(g1_errors))
else:
    pass_gate("G1", "archive structure, ApplicationPath, app, extensions, and MNN.framework present")

# --- G2: Device-only Mach-O architecture & platform (arm64 / IOS) ---
g2_errors = []
expected_bins = [
    ("EnviousWispr", app_bin),
    ("EnviousWisprKeyboard", kb_bin),
    ("EnviousWisprWidgets", widgets_bin),
    ("MNN", mnn_bin),
]
for label, p in expected_bins:
    if not os.path.isfile(p):
        g2_errors.append(f"missing expected Mach-O binary {label}: {p}")

discovered_macho = []
if os.path.isdir(app_bundle):
    for root, _, files in os.walk(app_bundle, followlinks=False):
        for name in sorted(files):
            full = os.path.join(root, name)
            if os.path.islink(full):
                continue
            fres = run_cmd(["file", "-b", full])
            if "Mach-O" in fres.stdout:
                discovered_macho.append(full)

expected_set = {os.path.realpath(p) for _, p in expected_bins if os.path.isfile(p)}
discovered_set = {os.path.realpath(p) for p in discovered_macho}
for label, p in expected_bins:
    if os.path.isfile(p) and os.path.realpath(p) not in discovered_set:
        g2_errors.append(f"{label} exists at {p} but is not a valid Mach-O binary")

for macho in discovered_macho:
    rel = os.path.relpath(macho, app_bundle)
    lipo_res = run_cmd(["lipo", "-archs", macho])
    if lipo_res.returncode != 0:
        g2_errors.append(f"lipo -archs failed on {rel}: {lipo_res.stderr.strip()}")
    else:
        archs = lipo_res.stdout.strip()
        if archs != "arm64":
            g2_errors.append(f"{rel} has archs {archs!r}, expected 'arm64' only")

    vtool_res = run_cmd(["vtool", "-show-build", macho])
    if vtool_res.returncode != 0:
        g2_errors.append(f"vtool -show-build failed on {rel}: {vtool_res.stderr.strip()}")
    else:
        vout = vtool_res.stdout
        platforms = re.findall(r"(?m)^\s*platform\s+(\S+)\s*$", vout)
        if not platforms or any(plat != "IOS" for plat in platforms):
            g2_errors.append(f"{rel} has vtool platforms {platforms!r}, expected ['IOS'] only")
        minos_list = re.findall(r"(?m)^\s*minos\s+(\S+)\s*$", vout)
        expected_minos = "26.0"
        if is_tester and rel == "Frameworks/Sentry.framework/Sentry":
            # Sentry's code is in the app. Xcode leaves this empty file, for its privacy manifest,
            # and marks it so.
            nm_res = run_cmd(["nm", macho])
            if nm_res.returncode != 0 or nm_res.stdout.strip():
                g2_errors.append(f"{rel} is not the empty file that Xcode leaves")
            expected_minos = "100.0"
        if not minos_list or any(m != expected_minos for m in minos_list):
            g2_errors.append(f"{rel} has vtool minos {minos_list!r}, expected [{expected_minos!r}] only")

mnn_info_path = os.path.join(mnn_fw, "Info.plist")
mnn_info = None
if not os.path.isfile(mnn_info_path):
    g2_errors.append("missing MNN.framework/Info.plist")
else:
    try:
        mnn_info = load_plist(mnn_info_path)
        sup_plats = mnn_info.get("CFBundleSupportedPlatforms")
        if not isinstance(sup_plats, list) or "iPhoneOS" not in sup_plats or "iPhoneSimulator" in sup_plats:
            g2_errors.append(f"MNN.framework CFBundleSupportedPlatforms is {sup_plats!r}, expected ['iPhoneOS']")
    except Exception as exc:
        g2_errors.append(str(exc))

if g2_errors:
    fail_gate("G2", "; ".join(g2_errors))
else:
    pass_gate("G2", f"{len(discovered_macho)} Mach-O binary/binaries verified arm64 IOS minos 26.0")

# --- G3: No Simulator-only code or #if targetEnvironment(simulator) symbols/strings ---
g3_tokens = [
    "SimulatorSpeech",
    "SimulatorLanguages",
    "SimulatorMicrophone",
    "SimulatorModel",
    "StandInEngine",
    "FocusLog",
    "ew.focus.dropped",
    "ew.focus",
    "simulatorLongest",
    "simulatorWarning",
    "simulatorDictateAfter",
    "simulatorDownload",
    "standInModel",
    "standInReset",
    "modelServerKept",
    "modelFreeSpace",
    "modelHoldCheck",
    "stand-in.invalid",
    "Simulator recording",
    "EG-1 heard:",
]
g3_errors = []
for label, bin_path in [("EnviousWispr", app_bin), ("EnviousWisprKeyboard", kb_bin), ("EnviousWisprWidgets", widgets_bin)]:
    if not os.path.isfile(bin_path):
        g3_errors.append(f"missing binary {label}: {bin_path}")
        continue
    s_res = run_cmd(["xcrun", "strings", "-a", bin_path])
    if s_res.returncode != 0:
        g3_errors.append(f"xcrun strings failed on {label}: {s_res.stderr.strip()}")
        continue
    nm_res = run_cmd(["xcrun", "nm", bin_path])
    combined = (s_res.stdout + "\n" + nm_res.stdout).replace("SIMULATOR_MODEL_IDENTIFIER", "").replace("offerEG1", "")
    hits = [tok for tok in g3_tokens if tok in combined]
    if hits:
        g3_errors.append(f"{label} contains simulator-only token(s): {', '.join(hits)}")

if g3_errors:
    fail_gate("G3", "; ".join(g3_errors))
else:
    pass_gate("G3", "zero simulator-only symbols or strings in App, Keyboard, and Widgets")

# --- G4: What each extension carries of EG-1 ---
# The keyboard polishes with EG-1 and uses the app's one MNN.framework. The widgets carry neither.
g4_errors = []
g4_nm_forbidden = ["EnviousWisprEG1", "EG1Engine", "EG1Polish", "EG1Choice", "CEG1", "MNN"]
for label, ext_bundle, ext_bin, may_polish in [
    ("EnviousWisprKeyboard.appex", kb_bundle, kb_bin, True),
    ("EnviousWisprWidgets.appex", widgets_bundle, widgets_bin, False),
]:
    if not os.path.isdir(ext_bundle) or not os.path.isfile(ext_bin):
        g4_errors.append(f"missing extension bundle or binary for {label}")
        continue
    ot_res = run_cmd(["otool", "-L", ext_bin])
    if ot_res.returncode != 0:
        g4_errors.append(f"otool -L failed on {label}: {ot_res.stderr.strip()}")
    elif may_polish:
        if "@rpath/MNN.framework/MNN" not in ot_res.stdout:
            g4_errors.append(f"{label} does not link @rpath/MNN.framework/MNN")
        load_res = run_cmd(["otool", "-l", ext_bin])
        if "@executable_path/../../Frameworks" not in load_res.stdout:
            g4_errors.append(f"{label} has no runpath to the app's Frameworks")
    else:
        for line in ot_res.stdout.splitlines()[1:]:
            if "MNN" in line or "EnviousWisprEG1" in line:
                g4_errors.append(f"{label} links forbidden library: {line.strip()}")
        nm_res = run_cmd(["xcrun", "nm", ext_bin])
        for tok in g4_nm_forbidden:
            if tok in nm_res.stdout:
                g4_errors.append(f"{label} symbol table references {tok}")
    mnn_files = []
    for root, dirs, files in os.walk(ext_bundle, followlinks=False):
        for entry in dirs + files:
            if "MNN" in entry:
                mnn_files.append(os.path.relpath(os.path.join(root, entry), ext_bundle))
    if mnn_files:
        g4_errors.append(f"{label} embeds MNN-named item(s): {', '.join(mnn_files)}")

if not os.path.isfile(app_bin):
    g4_errors.append(f"missing app binary: {app_bin}")
else:
    app_ot = run_cmd(["otool", "-L", app_bin])
    if app_ot.returncode != 0:
        g4_errors.append(f"otool -L failed on EnviousWispr: {app_ot.stderr.strip()}")
    elif "@rpath/MNN.framework/MNN" not in app_ot.stdout:
        g4_errors.append("EnviousWispr binary does not link @rpath/MNN.framework/MNN")

if g4_errors:
    fail_gate("G4", "; ".join(g4_errors))
else:
    pass_gate("G4", "App and Keyboard link the one @rpath/MNN.framework/MNN; no extension embeds it; Widgets carry no EG-1")

# --- G5: Privacy manifests (PrivacyInfo.xcprivacy) & Required-Reason API coverage ---
g5_errors = []
expected_manifests = [
    (
        "EnviousWispr.app",
        os.path.join(app_bundle, "PrivacyInfo.xcprivacy"),
        {
            "NSPrivacyAccessedAPICategoryUserDefaults": {"1C8F.1", "CA92.1"},
            "NSPrivacyAccessedAPICategorySystemBootTime": {"35F9.1"},
            "NSPrivacyAccessedAPICategoryFileTimestamp": {"C617.1"},
            "NSPrivacyAccessedAPICategoryDiskSpace": {"85F4.1", "E174.1"},
        },
        True,
    ),
    (
        "EnviousWisprKeyboard.appex",
        os.path.join(kb_bundle, "PrivacyInfo.xcprivacy"),
        {
            "NSPrivacyAccessedAPICategoryUserDefaults": {"1C8F.1"},
            "NSPrivacyAccessedAPICategorySystemBootTime": {"35F9.1"},
            "NSPrivacyAccessedAPICategoryFileTimestamp": {"C617.1"},
        },
        True,
    ),
    (
        "MNN.framework",
        os.path.join(mnn_fw, "PrivacyInfo.xcprivacy"),
        {
            "NSPrivacyAccessedAPICategoryFileTimestamp": {"C617.1"},
        },
        True,
    ),
    (
        "EnviousWisprWidgets.appex",
        os.path.join(widgets_bundle, "PrivacyInfo.xcprivacy"),
        {},
        False,
    ),
]

# What a tester build sends us. The App Store's collects nothing.
tester_collects = {
    "NSPrivacyCollectedDataType" + name
    for name in (
        "OtherUserContent", "DeviceID", "ProductInteraction", "CrashData", "PerformanceData", "OtherDiagnosticData",
    )
}

declared_categories = {}
for label, manifest_path, req_cats, required in expected_manifests:
    declared_categories[label] = set()
    if not os.path.isfile(manifest_path):
        if required:
            g5_errors.append(f"missing PrivacyInfo.xcprivacy in {label}: {manifest_path}")
        continue
    try:
        plist_data = load_plist(manifest_path)
    except Exception as exc:
        g5_errors.append(str(exc))
        continue

    if plist_data.get("NSPrivacyTracking") is not False:
        g5_errors.append(f"{label} NSPrivacyTracking must be false")
    collected = plist_data.get("NSPrivacyCollectedDataTypes")
    if is_tester and label in ("EnviousWispr.app", "EnviousWisprKeyboard.appex"):
        named = {i.get("NSPrivacyCollectedDataType") for i in collected or [] if isinstance(i, dict)}
        if named != tester_collects:
            g5_errors.append(f"{label} NSPrivacyCollectedDataTypes is {sorted(map(str, named))}, expected a tester build's")
    elif not isinstance(collected, list) or len(collected) != 0:
        g5_errors.append(f"{label} NSPrivacyCollectedDataTypes must be an empty array")

    found_cats = {}
    api_types = plist_data.get("NSPrivacyAccessedAPITypes")
    if not isinstance(api_types, list):
        g5_errors.append(f"{label} NSPrivacyAccessedAPITypes must be an array")
    else:
        for item in api_types:
            if not isinstance(item, dict):
                continue
            cat = item.get("NSPrivacyAccessedAPIType")
            reasons = set(item.get("NSPrivacyAccessedAPITypeReasons") or [])
            if isinstance(cat, str):
                found_cats.setdefault(cat, set()).update(reasons)
                declared_categories[label].add(cat)

    for req_cat, req_reasons in req_cats.items():
        if req_cat not in found_cats:
            g5_errors.append(f"{label} PrivacyInfo.xcprivacy missing category {req_cat}")
        else:
            missing_reasons = sorted(req_reasons - found_cats[req_cat])
            if missing_reasons:
                g5_errors.append(
                    f"{label} PrivacyInfo.xcprivacy {req_cat} missing reason(s): {', '.join(missing_reasons)}"
                )

binary_manifest_map = [
    ("EnviousWispr.app", app_bin),
    ("EnviousWisprKeyboard.appex", kb_bin),
    ("EnviousWisprWidgets.appex", widgets_bin),
    ("MNN.framework", mnn_bin),
]

for bundle_label, bin_path in binary_manifest_map:
    if not os.path.isfile(bin_path):
        continue
    nmu_res = run_cmd(["xcrun", "nm", "-u", bin_path])
    str_res = run_cmd(["xcrun", "strings", "-a", bin_path])
    nmu_text = nmu_res.stdout
    both_text = nmu_text + "\n" + str_res.stdout

    detected = set()
    if (
        re.search(r"(?m)^(?:.*\s)?_(?:stat|fstat|lstat|getattrlist|fgetattrlist)(?:\$INODE64)?\s*$", nmu_text)
        or any(tok in both_text for tok in ("NSFileCreationDate", "NSFileModificationDate", "NSURLContentModificationDateKey", "NSURLCreationDateKey"))
    ):
        detected.add("NSPrivacyAccessedAPICategoryFileTimestamp")

    if any(tok in both_text for tok in ("NSUserDefaults", "CFPreferences")):
        detected.add("NSPrivacyAccessedAPICategoryUserDefaults")

    if any(tok in both_text for tok in ("systemUptime", "KERN_BOOTTIME", "boottime")):
        detected.add("NSPrivacyAccessedAPICategorySystemBootTime")

    if (
        re.search(r"(?m)^(?:.*\s)?_(?:statfs|fstatfs)(?:\$INODE64)?\s*$", nmu_text)
        or any(tok in both_text for tok in ("volumeAvailableCapacity", "NSFileSystemFreeSize", "NSFileSystemSize", "NSURLVolumeAvailableCapacityKey"))
    ):
        detected.add("NSPrivacyAccessedAPICategoryDiskSpace")

    undeclared = sorted(detected - declared_categories.get(bundle_label, set()))
    if undeclared:
        g5_errors.append(
            f"{bundle_label} binary uses required-reason API(s) not declared in PrivacyInfo.xcprivacy: {', '.join(undeclared)}"
        )

if g5_errors:
    fail_gate("G5", "; ".join(g5_errors))
else:
    pass_gate("G5", "PrivacyInfo.xcprivacy manifests and required-reason API coverage verified across all 4 binaries")

# --- G6: Info.plist permissions, compliance, icon/assets, fonts, and notices ---
g6_errors = []
app_info = None
kb_info = None
widgets_info = None

app_info_path = os.path.join(app_bundle, "Info.plist")
if not os.path.isfile(app_info_path):
    g6_errors.append("missing EnviousWispr.app/Info.plist")
else:
    try:
        app_info = load_plist(app_info_path)
        if app_info.get("CFBundleIdentifier") != "com.enviouswispr.ios":
            g6_errors.append(f"App CFBundleIdentifier is {app_info.get('CFBundleIdentifier')!r}, expected 'com.enviouswispr.ios'")
        mic = app_info.get("NSMicrophoneUsageDescription")
        if not isinstance(mic, str) or not mic.strip():
            g6_errors.append("App NSMicrophoneUsageDescription missing or empty")
        if app_info.get("ITSAppUsesNonExemptEncryption") is not False:
            g6_errors.append(f"App ITSAppUsesNonExemptEncryption is {app_info.get('ITSAppUsesNonExemptEncryption')!r}, expected false")
        bg = app_info.get("UIBackgroundModes")
        if not isinstance(bg, list) or "audio" not in bg:
            g6_errors.append(f"App UIBackgroundModes missing 'audio': {bg!r}")
        if app_info.get("NSSupportsLiveActivities") is not True:
            g6_errors.append(f"App NSSupportsLiveActivities is {app_info.get('NSSupportsLiveActivities')!r}, expected true")
        fonts = app_info.get("UIAppFonts")
        if not isinstance(fonts, list) or "PlusJakartaSans-Bold.ttf" not in fonts:
            g6_errors.append(f"App UIAppFonts missing 'PlusJakartaSans-Bold.ttf': {fonts!r}")
        if not os.path.isfile(os.path.join(app_bundle, "PlusJakartaSans-Bold.ttf")):
            g6_errors.append("missing EnviousWispr.app/PlusJakartaSans-Bold.ttf")
        if not os.path.isfile(os.path.join(app_bundle, "THIRD_PARTY_NOTICES.md")):
            g6_errors.append("missing EnviousWispr.app/THIRD_PARTY_NOTICES.md")
        fam = app_info.get("UIDeviceFamily")
        try:
            fam_ints = [int(x) for x in fam] if isinstance(fam, list) else []
        except Exception:
            fam_ints = []
        if fam_ints != [1]:
            g6_errors.append(f"App UIDeviceFamily is {fam!r}, expected [1]")

        primary_icon = None
        icons_dict = app_info.get("CFBundleIcons")
        if isinstance(icons_dict, dict):
            prim = icons_dict.get("CFBundlePrimaryIcon")
            if isinstance(prim, dict):
                primary_icon = prim.get("CFBundleIconName")
        top_icon = app_info.get("CFBundleIconName")
        icon_name = primary_icon if isinstance(primary_icon, str) and primary_icon.strip() else (
            top_icon if isinstance(top_icon, str) and top_icon.strip() else None
        )
        if not icon_name:
            g6_errors.append("App Info.plist missing CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName or CFBundleIconName")

        assets_car = os.path.join(app_bundle, "Assets.car")
        if not os.path.isfile(assets_car):
            g6_errors.append("missing EnviousWispr.app/Assets.car")
        else:
            au_res = run_cmd(["xcrun", "assetutil", "--info", assets_car])
            if au_res.returncode != 0:
                g6_errors.append(f"xcrun assetutil --info failed: {au_res.stderr.strip()}")
            else:
                try:
                    assets_json = json.loads(au_res.stdout)
                    names = {e.get("Name") for e in assets_json if isinstance(e, dict) and isinstance(e.get("Name"), str)}
                    if "AppIcon" not in names:
                        g6_errors.append(f"Assets.car does not contain 'AppIcon' (found: {sorted(names)[:10]})")
                    elif icon_name and icon_name != "AppIcon" and icon_name not in names:
                        g6_errors.append(f"Assets.car does not contain declared icon {icon_name!r}")
                except Exception as exc:
                    g6_errors.append(f"failed to parse assetutil JSON: {exc}")
    except Exception as exc:
        g6_errors.append(str(exc))

kb_info_path = os.path.join(kb_bundle, "Info.plist")
if not os.path.isfile(kb_info_path):
    g6_errors.append("missing EnviousWisprKeyboard.appex/Info.plist")
else:
    try:
        kb_info = load_plist(kb_info_path)
        if kb_info.get("CFBundleIdentifier") != "com.enviouswispr.ios.keyboard":
            g6_errors.append(f"Keyboard CFBundleIdentifier is {kb_info.get('CFBundleIdentifier')!r}, expected 'com.enviouswispr.ios.keyboard'")
        kb_mic = kb_info.get("NSMicrophoneUsageDescription")
        if not isinstance(kb_mic, str) or not kb_mic.strip():
            g6_errors.append("Keyboard NSMicrophoneUsageDescription missing or empty")
        ext = kb_info.get("NSExtension")
        if not isinstance(ext, dict):
            g6_errors.append("Keyboard Info.plist missing NSExtension dictionary")
        else:
            if ext.get("NSExtensionPointIdentifier") != "com.apple.keyboard-service":
                g6_errors.append(f"Keyboard NSExtensionPointIdentifier is {ext.get('NSExtensionPointIdentifier')!r}")
            attrs = ext.get("NSExtensionAttributes")
            if not isinstance(attrs, dict):
                g6_errors.append("Keyboard NSExtension missing NSExtensionAttributes dictionary")
            else:
                if attrs.get("RequestsOpenAccess") is not True:
                    g6_errors.append(f"Keyboard RequestsOpenAccess is {attrs.get('RequestsOpenAccess')!r}, expected true")
                if attrs.get("IsASCIICapable") is not True:
                    g6_errors.append(f"Keyboard IsASCIICapable is {attrs.get('IsASCIICapable')!r}, expected true")
                if attrs.get("PrimaryLanguage") != "en-US":
                    g6_errors.append(f"Keyboard PrimaryLanguage is {attrs.get('PrimaryLanguage')!r}, expected 'en-US'")
    except Exception as exc:
        g6_errors.append(str(exc))

widgets_info_path = os.path.join(widgets_bundle, "Info.plist")
if not os.path.isfile(widgets_info_path):
    g6_errors.append("missing EnviousWisprWidgets.appex/Info.plist")
else:
    try:
        widgets_info = load_plist(widgets_info_path)
        if widgets_info.get("CFBundleIdentifier") != "com.enviouswispr.ios.widgets":
            g6_errors.append(f"Widgets CFBundleIdentifier is {widgets_info.get('CFBundleIdentifier')!r}, expected 'com.enviouswispr.ios.widgets'")
        w_ext = widgets_info.get("NSExtension")
        if not isinstance(w_ext, dict) or w_ext.get("NSExtensionPointIdentifier") != "com.apple.widgetkit-extension":
            g6_errors.append(f"Widgets NSExtensionPointIdentifier is invalid: {w_ext!r}")
    except Exception as exc:
        g6_errors.append(str(exc))

if g6_errors:
    fail_gate("G6", "; ".join(g6_errors))
else:
    pass_gate("G6", "Info.plist permissions, export compliance, AppIcon/Assets.car, font, notices, and extensions verified")

# --- G7: Version, build number, and deployment target consistency ---
g7_errors = []
plist_pairs = [
    ("EnviousWispr.app", app_info),
    ("EnviousWisprKeyboard.appex", kb_info),
    ("EnviousWisprWidgets.appex", widgets_info),
]
short_versions = {}
build_versions = {}
for label, info in plist_pairs:
    if info is None:
        g7_errors.append(f"cannot read {label} Info.plist for version check")
        continue
    sv = info.get("CFBundleShortVersionString")
    bv = info.get("CFBundleVersion")
    mos = info.get("MinimumOSVersion")
    if not isinstance(sv, str) or not sv.strip():
        g7_errors.append(f"{label} missing CFBundleShortVersionString")
    else:
        short_versions[label] = sv
    if not isinstance(bv, str) or not bv.strip():
        g7_errors.append(f"{label} missing CFBundleVersion")
    else:
        build_versions[label] = bv
    if mos != "26.0":
        g7_errors.append(f"{label} MinimumOSVersion is {mos!r}, expected '26.0'")

if mnn_info is None:
    g7_errors.append("cannot read MNN.framework Info.plist for MinimumOSVersion check")
elif mnn_info.get("MinimumOSVersion") != "26.0":
    g7_errors.append(f"MNN.framework MinimumOSVersion is {mnn_info.get('MinimumOSVersion')!r}, expected '26.0'")

if len(set(short_versions.values())) > 1:
    g7_errors.append(f"CFBundleShortVersionString mismatch: {short_versions}")
if len(set(build_versions.values())) > 1:
    g7_errors.append(f"CFBundleVersion mismatch: {build_versions}")
if expected_build:
    for label, bv in build_versions.items():
        if bv != expected_build:
            g7_errors.append(f"{label} CFBundleVersion is {bv!r}, expected {expected_build!r}")

archive_short_ver = next(iter(short_versions.values()), "unknown")
archive_build_ver = next(iter(build_versions.values()), "unknown")

if g7_errors:
    fail_gate("G7", "; ".join(g7_errors))
else:
    pass_gate("G7", f"CFBundleShortVersionString={archive_short_ver}, CFBundleVersion={archive_build_ver}, MinimumOSVersion=26.0")

# --- G8: Entitlements (group.com.enviouswispr.ios) & signing-mode validation ---
g8_errors = []
required_app_group = "group.com.enviouswispr.ios"
expected_team = "9UT54V24XG"


def check_entitlements_dict(label, ent, check_team):
    errs = []
    groups = ent.get("com.apple.security.application-groups")
    if not isinstance(groups, list) or required_app_group not in groups:
        errs.append(f"{label} entitlements missing '{required_app_group}' in com.apple.security.application-groups (got {groups!r})")
    if check_team:
        team = ent.get("com.apple.developer.team-identifier")
        if team != expected_team:
            errs.append(f"{label} com.apple.developer.team-identifier is {team!r}, expected '{expected_team}'")
    return errs


if strict_signed:
    if not os.path.isdir(app_bundle):
        g8_errors.append(f"missing {app_bundle} for codesign verification")
    else:
        cs_res = run_cmd(["codesign", "--verify", "--deep", "--strict", "--verbose=2", app_bundle])
        if cs_res.returncode != 0:
            g8_errors.append(f"codesign --verify failed: {(cs_res.stderr or cs_res.stdout).strip()}")
        for label, bpath in [
            ("EnviousWispr.app", app_bundle),
            ("EnviousWisprKeyboard.appex", kb_bundle),
            ("EnviousWisprWidgets.appex", widgets_bundle),
        ]:
            if not os.path.exists(bpath):
                g8_errors.append(f"missing {label} for codesign entitlements check")
                continue
            ent_res = run_cmd(["codesign", "-d", "--entitlements", "-", "--xml", bpath])
            if ent_res.returncode != 0:
                g8_errors.append(f"codesign -d --entitlements failed on {label}: {ent_res.stderr.strip()}")
                continue
            if not ent_res.stdout.strip():
                g8_errors.append(f"{label} has empty embedded entitlements")
                continue
            try:
                ent_dict = load_plist_bytes(ent_res.stdout.encode("utf-8"), label)
                g8_errors.extend(check_entitlements_dict(label, ent_dict, True))
            except Exception as exc:
                g8_errors.append(str(exc))
else:
    if ent_app_path and ent_kb_path and ent_widgets_path:
        for label, ep in [
            ("EnviousWispr", ent_app_path),
            ("EnviousWisprKeyboard", ent_kb_path),
            ("EnviousWisprWidgets", ent_widgets_path),
        ]:
            if not os.path.isfile(ep):
                g8_errors.append(f"missing {label} entitlements plist: {ep}")
                continue
            try:
                ent_dict = load_plist(ep)
                g8_errors.extend(check_entitlements_dict(label, ent_dict, False))
            except Exception as exc:
                g8_errors.append(str(exc))
    elif is_verify_only:
        g8_errors.append(
            "G8 NOT VERIFIED: unsigned archive (pass --signed for signed verification, or --entitlements-app, --entitlements-keyboard and --entitlements-widgets)"
        )
    else:
        g8_errors.append("missing resolved entitlements files for live unsigned build")

if g8_errors:
    fail_gate("G8", "; ".join(g8_errors))
else:
    if strict_signed:
        pass_gate("G8", f"signed verification passed (team {expected_team}, app group {required_app_group})")
    else:
        pass_gate("G8", f"unsigned entitlements verified ({required_app_group} in App, Keyboard and Widgets)")

# --- G9: dSYM presence and Mach-O UUID match ---
g9_errors = []
g9_warnings = []
dsyms_dir = os.path.join(archive_path, "dSYMs")


def get_arm64_uuids(path):
    res = run_cmd(["xcrun", "dwarfdump", "--uuid", path])
    if res.returncode != 0:
        return None, (res.stderr or res.stdout).strip()
    uuids = re.findall(r"UUID:\s+([0-9A-Fa-f-]+)\s+\(arm64\)", res.stdout)
    return [u.upper() for u in uuids], ""


required_dsyms = [
    ("EnviousWispr", app_bin, os.path.join(dsyms_dir, "EnviousWispr.app.dSYM")),
    ("EnviousWisprKeyboard", kb_bin, os.path.join(dsyms_dir, "EnviousWisprKeyboard.appex.dSYM")),
    ("EnviousWisprWidgets", widgets_bin, os.path.join(dsyms_dir, "EnviousWisprWidgets.appex.dSYM")),
    ("MNN.framework", mnn_bin, os.path.join(dsyms_dir, "MNN.framework.dSYM")),
]
for label, bin_path, dsym_path in required_dsyms:
    if not os.path.isdir(dsym_path):
        g9_errors.append(f"missing required dSYM: {dsym_path}")
        continue
    if not os.path.isfile(bin_path):
        g9_errors.append(f"missing binary for dSYM UUID check: {bin_path}")
        continue
    bin_uuids, b_err = get_arm64_uuids(bin_path)
    dsym_uuids, d_err = get_arm64_uuids(dsym_path)
    if bin_uuids is None or not bin_uuids:
        g9_errors.append(f"failed to extract arm64 UUID from {label}: {b_err}")
    elif dsym_uuids is None or not dsym_uuids:
        g9_errors.append(f"failed to extract arm64 UUID from {os.path.basename(dsym_path)}: {d_err}")
    elif bin_uuids != dsym_uuids:
        g9_errors.append(f"{label} UUID {bin_uuids} does not match {os.path.basename(dsym_path)} UUID {dsym_uuids}")

if g9_errors:
    fail_gate("G9", "; ".join(g9_errors))
else:
    pass_gate("G9", "all 4 dSYMs present with matching arm64 UUIDs")

# --- G10: What sends dictated words is in a tester build only ---
# TesterReports and com.enviouswispr.ios.tester stay in an App Store build: it deletes both.
g10_errors = []
g10_tokens = [
    "DictationReport", "TesterOutbox", "EnviousWisprTester", "PhoneFacts", "TesterWords", "TesterReportsURL", "TesterKey",
]
# Crash reports are the app's alone.
g10_crash_tokens = ["SentrySDK", "EnviousWisprCrashes", "TesterCrashes"]
for label, bundle, bin_path in [
    ("EnviousWispr.app", app_bundle, app_bin),
    ("EnviousWisprKeyboard.appex", kb_bundle, kb_bin),
    ("EnviousWisprWidgets.appex", widgets_bundle, widgets_bin),
]:
    try:
        info = load_plist(os.path.join(bundle, "Info.plist"))
    except Exception as exc:
        g10_errors.append(str(exc))
        continue
    # Every byte: strings reads only the sections it knows.
    try:
        with open(bin_path, "rb") as f:
            found = "\n".join(info).encode() + f.read()
    except OSError as exc:
        g10_errors.append(str(exc))
        continue
    crash_hits = [tok for tok in g10_crash_tokens if tok.encode() in found]
    hits = [tok for tok in g10_tokens if tok.encode() in found]
    if is_tester and label == "EnviousWispr.app":
        if "SentrySDK" not in crash_hits:
            g10_errors.append(f"{label} does not report its crashes")
        if not re.search(os.environ["CRASHES_URL_PATTERN"], str(info.get("TesterCrashesURL", ""))):
            g10_errors.append(f"{label}: TesterCrashesURL is not the DSN of a Sentry project")
    elif crash_hits:
        g10_errors.append(f"{label} contains crash reporting: {', '.join(crash_hits)}")
    if not is_tester or label == "EnviousWisprWidgets.appex":
        if hits:
            g10_errors.append(f"{label} contains tester code: {', '.join(hits)}")
        continue
    if "TesterOutbox" not in hits:
        g10_errors.append(f"{label} has no tester code")
    if not str(info.get("TesterReportsURL", "")).startswith("https://") or not info.get("TesterKey"):
        g10_errors.append(f"{label} does not say where its reports go")

if g10_errors:
    fail_gate("G10", "; ".join(g10_errors))
elif is_tester:
    pass_gate("G10", "a TESTER build: App and Keyboard report to our server and App its crashes, Widgets nothing")
else:
    pass_gate("G10", "no tester code in App, Keyboard or Widgets")

# --- R3: Size Report (single payload walk + single ZIP_DEFLATED compresslevel=6 pass) ---
size_payload = None
if os.path.isdir(app_bundle):
    components = {
        "EnviousWispr (core app)": {"uncompressed_bytes": 0, "compressed_bytes": 0, "files": 0},
        "MNN.framework": {"uncompressed_bytes": 0, "compressed_bytes": 0, "files": 0},
        "EnviousWisprKeyboard.appex": {"uncompressed_bytes": 0, "compressed_bytes": 0, "files": 0},
        "EnviousWisprWidgets.appex": {"uncompressed_bytes": 0, "compressed_bytes": 0, "files": 0},
    }
    file_entries = []

    with tempfile.TemporaryDirectory() as tmpdir:
        ipa_path = os.path.join(tmpdir, "payload.ipa")
        with zipfile.ZipFile(ipa_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
            for root, dirs, files in os.walk(app_bundle, followlinks=False):
                dirs.sort()
                for name in sorted(files):
                    full = os.path.join(root, name)
                    if os.path.islink(full):
                        continue
                    rel = os.path.relpath(full, app_bundle).replace(os.sep, "/")
                    if rel.startswith("Frameworks/MNN.framework/"):
                        comp = "MNN.framework"
                    elif rel.startswith("PlugIns/EnviousWisprKeyboard.appex/"):
                        comp = "EnviousWisprKeyboard.appex"
                    elif rel.startswith("PlugIns/EnviousWisprWidgets.appex/"):
                        comp = "EnviousWisprWidgets.appex"
                    else:
                        comp = "EnviousWispr (core app)"

                    arcname = f"Payload/EnviousWispr.app/{rel}"
                    zf.write(full, arcname)
                    zinfo = zf.getinfo(arcname)
                    raw_sz = zinfo.file_size
                    comp_sz = zinfo.compress_size

                    components[comp]["uncompressed_bytes"] += raw_sz
                    components[comp]["compressed_bytes"] += comp_sz
                    components[comp]["files"] += 1
                    file_entries.append({
                        "path": rel,
                        "component": comp,
                        "uncompressed_bytes": raw_sz,
                        "compressed_bytes": comp_sz,
                    })
        ipa_total_bytes = os.path.getsize(ipa_path)

    du_res = run_cmd(["du", "-sk", app_bundle])
    du_kib = None
    if du_res.returncode == 0 and du_res.stdout.strip():
        try:
            du_kib = int(du_res.stdout.split()[0])
        except ValueError:
            du_kib = None

    total_uncompressed = sum(c["uncompressed_bytes"] for c in components.values())
    total_entry_compressed = sum(c["compressed_bytes"] for c in components.values())
    top_15 = sorted(file_entries, key=lambda x: (-x["uncompressed_bytes"], x["path"]))[:15]

    size_payload = {
        "estimate_disclaimer": (
            "Unsigned, unthinned payload estimate (local ZIP_DEFLATED compresslevel=6). "
            "Excludes Apple FairPlay DRM and per-device App Store Connect App Thinning."
        ),
        "kind": archive_kind,
        "signed_mode": strict_signed,
        "archive_path": archive_path,
        "version": archive_short_ver,
        "build_number": archive_build_ver,
        "git": {
            "commit": git_sha,
            "branch": git_branch,
            "status": git_status,
        },
        "du_sk_kib": du_kib,
        "total_uncompressed_bytes": total_uncompressed,
        "total_zip_entry_compressed_bytes": total_entry_compressed,
        "ipa_zip_bytes": ipa_total_bytes,
        "components": components,
        "top_15_largest_files": top_15,
        "gates": [
            {"gate": gid, "passed": ok, "detail": detail}
            for gid, ok, detail in gate_results
        ],
        "warnings": g9_warnings,
    }

    report_lines = [
        "EnviousWispr iOS Archive Verification & Size Report",
        f"Kind: {archive_kind}",
        f"Mode: {mode_label} | Signed verification: {strict_signed}",
        f"Archive: {archive_path}",
        f"Version: {archive_short_ver} ({archive_build_ver})",
        f"Git commit: {git_sha} | Branch: {git_branch} | Checkout: {git_status}",
        "",
        "Estimate note: Unsigned, unthinned payload estimate (ZIP_DEFLATED compresslevel=6).",
        "Excludes Apple FairPlay DRM and per-device App Thinning (requires signed App Store export).",
        "",
        "Totals:",
        f"  Installed (uncompressed): {total_uncompressed / 1_000_000:.2f} MB ({total_uncompressed} bytes)",
        f"  Disk usage (du -sk):      {du_kib if du_kib is not None else 'n/a'} KiB",
        f"  ZIP entry sum:            {total_entry_compressed / 1_000_000:.2f} MB ({total_entry_compressed} bytes)",
        f"  Full .ipa ZIP payload:    {ipa_total_bytes / 1_000_000:.2f} MB ({ipa_total_bytes} bytes)",
        "",
        "Component Breakdown (uncompressed / ZIP-compressed):",
    ]
    for cname, cdata in components.items():
        u_mb = cdata["uncompressed_bytes"] / 1_000_000
        c_mb = cdata["compressed_bytes"] / 1_000_000
        report_lines.append(
            f"  {cname:<28} {u_mb:7.2f} MB ({cdata['uncompressed_bytes']} B) / "
            f"{c_mb:7.2f} MB ({cdata['compressed_bytes']} B) [{cdata['files']} files]"
        )

    report_lines.extend(["", "Top 15 Largest Files:"])
    for idx, entry in enumerate(top_15, 1):
        u_mb = entry["uncompressed_bytes"] / 1_000_000
        c_mb = entry["compressed_bytes"] / 1_000_000
        report_lines.append(f"  {idx:2d}. {u_mb:7.2f} MB / {c_mb:7.2f} MB  {entry['path']}")

    report_lines.extend(["", "Gate Results:"])
    for gid, ok, detail in gate_results:
        status_str = "PASS" if ok else "FAIL"
        report_lines.append(f"  [{status_str}] {gid}: {detail}")
    if g9_warnings:
        report_lines.extend(["", "Warnings:"])
        report_lines.extend([f"  {w}" for w in g9_warnings])

    report_text = "\n".join(report_lines) + "\n"
    print("")
    print(report_text, end="")

    os.makedirs(os.path.dirname(report_txt_path) or ".", exist_ok=True)
    with open(report_txt_path, "w", encoding="utf-8") as f:
        f.write(report_text)
    with open(report_json_path, "w", encoding="utf-8") as f:
        json.dump(size_payload, f, indent=2)
        f.write("\n")
    print(f"Wrote report: {report_txt_path}")
    print(f"Wrote size JSON: {report_json_path}")

if failed_gates:
    print(f"Archive verification failed on gate(s): {', '.join(failed_gates)}", file=sys.stderr)
    sys.exit(1)
PY
}

if [ -n "$verify_only_path" ]; then
  pin_developer_dir_if_present
  strict_signed=0
  if [ "$verify_signed" = 1 ] || [ "$archive_sign" = 1 ]; then
    strict_signed=1
  fi
  if [ "$strict_signed" = 1 ]; then
    echo "Verifying archive in strict SIGNED mode (team 9UT54V24XG)."
  fi
  run_verification_and_report \
    "$archive_path" \
    "verify-only" \
    "$strict_signed" \
    "$build_number_arg" \
    "$entitlements_app_arg" \
    "$entitlements_keyboard_arg" \
    "$entitlements_widgets_arg" \
    "verify-only" \
    "verify-only" \
    "verify-only" \
    "$kind"
  exit 0
fi

# --- Live Archive Build Mode ---
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  in_git_repo=1
  if [ -n "$git_commit_arg" ] || [ -n "$git_branch_arg" ] || [ -n "$git_status_arg" ]; then
    if [ "$archive_sign" = 1 ]; then
      echo "error: --git-commit/--git-branch/--git-status overrides are not allowed in signed mode when .git is present." >&2
      exit 2
    fi
    echo "WARNING: ignoring --git-commit/--git-branch/--git-status overrides because .git is present; using live git state." >&2
  fi
  git_sha=$(git rev-parse HEAD 2>/dev/null || echo "unknown")
  git_branch=$(git symbolic-ref --short HEAD 2>/dev/null || echo "DETACHED")
  if [ -z "$(git status --porcelain 2>/dev/null)" ]; then
    git_dirty="clean"
  else
    git_dirty="dirty"
  fi
else
  in_git_repo=0
  git_sha="${git_commit_arg:-unknown (no .git)}"
  git_branch="${git_branch_arg:-unknown (no .git)}"
  git_dirty="${git_status_arg:-unknown (no .git)}"
fi

if [ "$archive_sign" = 1 ]; then
  echo "Signed archive mode enabled (ARCHIVE_SIGN=1 / --sign) for company team 9UT54V24XG."
  echo "Note: signed mode is untested until distribution certificates exist in the Keychain."
  if [ "$in_git_repo" != 1 ]; then
    echo "error: signed archive mode requires a real .git checkout to verify a clean 'main' branch (.git is absent)." >&2
    exit 1
  fi
  if [ "$git_dirty" != "clean" ] || [ "$git_branch" != "main" ]; then
    echo "error: signed archive mode requires a clean checkout on branch 'main' (found branch='$git_branch', status='$git_dirty')." >&2
    exit 1
  fi
else
  if [ "$in_git_repo" != 1 ]; then
    echo "WARNING: .git metadata is absent (snapshot build); using provenance commit='$git_sha', branch='$git_branch', status='$git_dirty'." >&2
  elif [ "$git_dirty" != "clean" ] || [ "$git_branch" != "main" ]; then
    echo "WARNING: building unsigned archive from non-main or dirty checkout (branch='$git_branch', status='$git_dirty')." >&2
  fi
fi

build_number=$(resolve_build_number)
if [ "$kind" = tester ]; then
  if [[ "${TUIST_TESTER_URL:-}" != https://* ]] || [ -z "${TUIST_TESTER_KEY:-}" ]; then
    echo "error: --tester needs TUIST_TESTER_URL (https) and TUIST_TESTER_KEY." >&2
    exit 2
  fi
  if [[ ! "${TUIST_TESTER_CRASHES_URL:-}" =~ $CRASHES_URL_PATTERN ]]; then
    echo "error: --tester needs TUIST_TESTER_CRASHES_URL, the DSN of the Sentry project." >&2
    exit 2
  fi
  export TUIST_TESTER=1
  # Above the App Store build of the same commit, and below the next one.
  build_number="$build_number.1"
else
  unset TUIST_TESTER TUIST_TESTER_URL TUIST_TESTER_KEY TUIST_TESTER_CRASHES_URL
fi

if [ -e "$archive_path" ]; then
  echo "error: archive destination already exists: $archive_path (refusing to overwrite; choose a new --output path)" >&2
  exit 1
fi

source scripts/xcode-env.sh

mnn_args=()
if [ "$fetch_mnn" = true ]; then
  mnn_args+=(--fetch)
fi
mnn_args+=(device)
scripts/build-mnn.sh "${mnn_args[@]}"

command -v tuist >/dev/null || { echo "error: tuist is missing from PATH." >&2; exit 1; }
tuist generate --no-open

entitlements_app_resolved=$(resolve_target_entitlements EnviousWispr)
entitlements_keyboard_resolved=$(resolve_target_entitlements EnviousWisprKeyboard)
entitlements_widgets_resolved=$(resolve_target_entitlements EnviousWisprWidgets)

signing_args=()
xcodebuild_flags=()
if [ "$archive_sign" = 1 ]; then
  signing_args=(
    "DEVELOPMENT_TEAM=9UT54V24XG"
    "CODE_SIGN_STYLE=Automatic"
    "CODE_SIGNING_ALLOWED=YES"
    "CODE_SIGNING_REQUIRED=YES"
  )
  if [ "$allow_provisioning_updates" != "0" ]; then
    xcodebuild_flags+=(-allowProvisioningUpdates)
  fi
else
  signing_args=(
    "CODE_SIGNING_ALLOWED=NO"
    "CODE_SIGNING_REQUIRED=NO"
    "CODE_SIGN_IDENTITY="
    "DEVELOPMENT_TEAM="
  )
fi

mkdir -p "$(dirname "$archive_path")"
default_derived_data=.derivedData-archive
[ "$kind" = store ] || default_derived_data=.derivedData-archive-tester
derived_data="${DERIVED_DATA_PATH:-$default_derived_data}"

xcodebuild \
  -workspace EnviousWispr.xcworkspace \
  -scheme EnviousWispr \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived_data" \
  -archivePath "$archive_path" \
  ARCHS=arm64 \
  ONLY_ACTIVE_ARCH=NO \
  DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
  CURRENT_PROJECT_VERSION="$build_number" \
  ${xcodebuild_flags[@]+"${xcodebuild_flags[@]}"} \
  "${signing_args[@]}" \
  archive

run_verification_and_report \
  "$archive_path" \
  "live-build" \
  "$archive_sign" \
  "$build_number" \
  "$entitlements_app_resolved" \
  "$entitlements_keyboard_resolved" \
  "$entitlements_widgets_resolved" \
  "$git_sha" \
  "$git_branch" \
  "$git_dirty" \
  "$kind"
