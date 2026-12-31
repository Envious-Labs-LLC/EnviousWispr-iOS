#!/bin/bash
# Tests R2 archive verification gates (G1-G10) in scripts/archive.sh by mutating
# disposable APFS clones (cp -c) of a single real .xcarchive outside the checkout.
#
# Usage:
#   scripts/test-archive.sh [--archive <path/to/EnviousWispr.xcarchive>]
#   scripts/test-archive.sh [<path/to/EnviousWispr.xcarchive>]
set -euo pipefail

caller_pwd="$PWD"
script_dir="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"

usage() {
  cat <<'EOF'
Usage: scripts/test-archive.sh [--archive <path>] [<path/to/EnviousWispr.xcarchive>]

Runs baseline positive verification and 26 negative-case mutation tests (G1-G10)
against disposable APFS clones (cp -c) of an existing EnviousWispr.xcarchive.

Options:
  --archive <path>   Path to an existing EnviousWispr.xcarchive.
                     If omitted, picks the newest .xcarchive under
                     build/mini/*/ or build/ in this worktree.
  -h, --help         Show this help text.
EOF
}

abs_from_caller() {
  python3 -c 'import os, sys; print(os.path.abspath(os.path.join(sys.argv[1], sys.argv[2])))' "$caller_pwd" "$1"
}

archive_arg=""
while (($# > 0)); do
  case "$1" in
    --archive)
      (($# >= 2)) || { echo "error: --archive requires a path" >&2; exit 2; }
      [ -z "$archive_arg" ] || { echo "error: multiple archive paths specified" >&2; exit 2; }
      archive_arg="$2"
      shift 2
      ;;
    --archive=*)
      [ -z "$archive_arg" ] || { echo "error: multiple archive paths specified" >&2; exit 2; }
      archive_arg="${1#--archive=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      [ -z "$archive_arg" ] || { echo "error: unexpected positional argument: $1" >&2; exit 2; }
      archive_arg="$1"
      shift
      ;;
  esac
done

cd "$repo_root"

if [ -n "$archive_arg" ]; then
  archive_path="$(abs_from_caller "$archive_arg")"
else
  archive_path=$(python3 - "$repo_root" <<'PY'
import glob, os, sys
root = sys.argv[1]
candidates = []
for pattern in (
    os.path.join(root, "build", "mini", "*", "*.xcarchive"),
    os.path.join(root, "build", "*.xcarchive"),
):
    for p in glob.glob(pattern):
        if os.path.isdir(p):
            candidates.append((os.path.getmtime(p), p))
if candidates:
    candidates.sort(key=lambda item: (item[0], item[1]), reverse=True)
    print(candidates[0][1])
PY
)
fi

if [ -z "$archive_path" ] || [ ! -d "$archive_path" ]; then
  cat >&2 <<EOF
error: no .xcarchive found to test${archive_path:+ ($archive_path)}.
Run scripts/archive.sh first to produce an unsigned archive, then re-run:
  scripts/test-archive.sh
or pass an explicit archive path:
  scripts/test-archive.sh --archive <path/to/EnviousWispr.xcarchive>
EOF
  exit 1
fi

# Pin DEVELOPER_DIR via scripts/xcode-env.sh when xcodebuild is available,
# or fall back directly to the pinned toolchain directory.
pinned_dev_dir="$HOME/Developer/Toolchains.noindex/Xcode-27.2.app/Contents/Developer"
if command -v xcodebuild >/dev/null 2>&1 && [ -f "$script_dir/xcode-env.sh" ]; then
  # shellcheck source=scripts/xcode-env.sh
  source "$script_dir/xcode-env.sh"
elif [ -z "${DEVELOPER_DIR:-}" ] && [ -d "$pinned_dev_dir" ]; then
  export DEVELOPER_DIR="$pinned_dev_dir"
fi

tmp_root="$(mktemp -d "${TMPDIR:-/tmp}/ew-test-archive.XXXXXX")"
cleanup() {
  rm -rf "$tmp_root"
}
trap cleanup EXIT

app_ent="$tmp_root/app.entitlements"
kb_ent="$tmp_root/keyboard.entitlements"
widgets_ent="$tmp_root/widgets.entitlements"

write_entitlements_plist() {
  local dest="$1"
  local include_group="$2"
  python3 - "$dest" "$include_group" <<'PY'
import plistlib, sys
dest, include_group = sys.argv[1], sys.argv[2] == "1"
data = {}
if include_group:
    data["com.apple.security.application-groups"] = ["group.com.enviouswispr.ios"]
with open(dest, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
}

write_entitlements_plist "$app_ent" 1
write_entitlements_plist "$kb_ent" 1
write_entitlements_plist "$widgets_ent" 1

total_cases=0
passed_cases=0
failed_cases=0

record_pass() {
  local case_id="$1"
  local detail="$2"
  total_cases=$((total_cases + 1))
  passed_cases=$((passed_cases + 1))
  echo "PASS [$case_id]: $detail"
}

record_fail() {
  local case_id="$1"
  local reason="$2"
  total_cases=$((total_cases + 1))
  failed_cases=$((failed_cases + 1))
  echo "FAIL [$case_id]: $reason" >&2
}

clone_archive() {
  local case_dir="$1"
  local src="${2:-$archive_path}"
  local clone_path="$case_dir/EnviousWispr.xcarchive"
  mkdir -p "$case_dir"
  cp -c -R -H "$src" "$clone_path"
  echo "$clone_path"
}

run_negative_case() {
  local case_id="$1"
  local expected_substr="$2"
  local mutate_fn="$3"
  shift 3
  local extra_substr="${1:-}"

  local case_dir="$tmp_root/case-$case_id"
  local clone
  clone="$(clone_archive "$case_dir")"
  local out_log="$case_dir/verify.log"

  local verify_args=(
    "--verify-only" "$clone"
    "--entitlements-app" "$app_ent"
    "--entitlements-keyboard" "$kb_ent"
    "--entitlements-widgets" "$widgets_ent"
  )

  # Mutation callback may override verify_args by setting CASE_VERIFY_ARGS_OVERRIDE=1
  # and populating CASE_VERIFY_ARGS array.
  CASE_VERIFY_ARGS_OVERRIDE=0
  CASE_VERIFY_ARGS=()
  if ! "$mutate_fn" "$case_dir" "$clone"; then
    record_fail "$case_id" "mutation setup failed"
    rm -rf "$case_dir"
    return 0
  fi

  if [ "$CASE_VERIFY_ARGS_OVERRIDE" = 1 ]; then
    verify_args=("${CASE_VERIFY_ARGS[@]}")
  fi

  local rc=0
  "$script_dir/archive.sh" "${verify_args[@]}" >"$out_log" 2>&1 || rc=$?

  if [ "$rc" -eq 0 ]; then
    record_fail "$case_id" "expected non-zero exit, got 0"
    sed -n '1,40p' "$out_log" >&2 || true
  elif ! grep -Fq -- "$expected_substr" "$out_log"; then
    record_fail "$case_id" "missing expected diagnostic '$expected_substr' (exit $rc)"
    grep -E 'FAIL \[|error:' "$out_log" >&2 || tail -n 20 "$out_log" >&2 || true
  elif [ -n "$extra_substr" ] && ! grep -Fq -- "$extra_substr" "$out_log"; then
    record_fail "$case_id" "missing expected diagnostic detail '$extra_substr' (exit $rc)"
    grep -E 'FAIL \[|error:' "$out_log" >&2 || tail -n 20 "$out_log" >&2 || true
  else
    record_pass "$case_id" "rejected with '$expected_substr'"
  fi

  rm -rf "$case_dir"
}

# Prevent inherited ARCHIVE_SIGN=1 from forcing signed verification on non-G8b cases.
export ARCHIVE_SIGN=0

# --- Baseline positive check ---
echo "Testing archive: $archive_path"
baseline_dir="$tmp_root/case-baseline"
baseline_clone="$(clone_archive "$baseline_dir")"
baseline_log="$baseline_dir/verify.log"
baseline_rc=0
"$script_dir/archive.sh" \
  --verify-only "$baseline_clone" \
  --entitlements-app "$app_ent" \
  --entitlements-keyboard "$kb_ent" \
  --entitlements-widgets "$widgets_ent" >"$baseline_log" 2>&1 || baseline_rc=$?

if [ "$baseline_rc" -ne 0 ]; then
  record_fail "BASELINE" "expected exit 0, got $baseline_rc"
  cat "$baseline_log" >&2
else
  missing_gates=""
  for gid in G1 G2 G3 G4 G5 G6 G7 G8 G9 G10; do
    if ! grep -Fq -- "PASS [$gid]:" "$baseline_log"; then
      missing_gates="${missing_gates:+$missing_gates, }$gid"
    fi
  done
  if [ -n "$missing_gates" ]; then
    record_fail "BASELINE" "exit 0 but missing PASS lines for: $missing_gates"
  else
    record_pass "BASELINE" "all gates G1-G10 passed"
  fi
fi
rm -rf "$baseline_dir"

# --- Symlink clone safety regression check ---
symlink_src="$tmp_root/symlink.xcarchive"
ln -s "$archive_path" "$symlink_src"
symlink_dir="$tmp_root/case-symlink"
symlink_clone="$(clone_archive "$symlink_dir" "$symlink_src")"
if [ -L "$symlink_clone" ] || [ ! -d "$symlink_clone" ]; then
  record_fail "SYMLINK_CLONE" "clone of symlinked archive is not a real directory"
else
  rm -rf "$symlink_clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprKeyboard.appex"
  if [ ! -d "$archive_path/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprKeyboard.appex" ]; then
    record_fail "SYMLINK_CLONE" "mutating symlink clone affected source archive"
  else
    record_pass "SYMLINK_CLONE" "cp -c -R -H materializes symlinked archive as isolated directory"
  fi
fi
rm -rf "$symlink_dir" "$symlink_src"

# --- Negative mutation callbacks ---
mutate_g1() {
  local _dir="$1"
  local clone="$2"
  rm -rf "$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprKeyboard.appex"
}

mutate_g2a() {
  local dir="$1"
  local clone="$2"
  local widgets_bin="$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprWidgets.appex/EnviousWisprWidgets"
  local tmp_bin="$dir/EnviousWisprWidgets.iossim"
  codesign --remove-signature "$widgets_bin" >/dev/null 2>&1 || true
  xcrun vtool -set-build-version iossim 26.0 26.0 -replace -output "$tmp_bin" "$widgets_bin"
  mv "$tmp_bin" "$widgets_bin"
  chmod +x "$widgets_bin"
}

mutate_g2b() {
  local _dir="$1"
  local clone="$2"
  local plist="$clone/Products/Applications/EnviousWispr.app/Frameworks/MNN.framework/Info.plist"
  python3 - "$plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    data = plistlib.load(f)
data["CFBundleSupportedPlatforms"] = ["iPhoneSimulator"]
with open(p, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
}

mutate_g3() {
  local _dir="$1"
  local clone="$2"
  local widgets_bin="$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprWidgets.appex/EnviousWisprWidgets"
  codesign --remove-signature "$widgets_bin" >/dev/null 2>&1 || true
  python3 - "$widgets_bin" <<'PY'
import subprocess, sys
bin_path = sys.argv[1]
target = b"ew.focus.dropped\x00"
out = subprocess.check_output(["xcrun", "strings", "-a", bin_path], text=True, errors="ignore")
avoid = ("NSPrivacy", "UserDefaults", "boottime", "stat", "MNN", "EG1", "CFBundle")
with open(bin_path, "r+b") as f:
    data = f.read()
    candidates = sorted(set(out.splitlines()), key=len, reverse=True)
    for pass_filter in (True, False):
        for line in candidates:
            if pass_filter and any(tok in line for tok in avoid):
                continue
            cand = line.encode("utf-8", errors="ignore")
            if len(cand) < len(target):
                continue
            pos = data.find(cand + b"\x00")
            if pos == -1:
                pos = data.find(cand)
            if pos != -1:
                f.seek(pos)
                f.write(target)
                sys.exit(0)
raise SystemExit("could not find replaceable cstring in EnviousWisprWidgets")
PY
  xcrun strings -a "$widgets_bin" | grep -Fq -- "ew.focus.dropped"
}

mutate_g4a() {
  local _dir="$1"
  local clone="$2"
  local app_bundle="$clone/Products/Applications/EnviousWispr.app"
  local fw_dir="$app_bundle/PlugIns/EnviousWisprKeyboard.appex/Frameworks"
  mkdir -p "$fw_dir"
  cp -c -R "$app_bundle/Frameworks/MNN.framework" "$fw_dir/MNN.framework"
}

mutate_g4b() {
  local _dir="$1"
  local clone="$2"
  local widgets_bin="$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprWidgets.appex/EnviousWisprWidgets"
  codesign --remove-signature "$widgets_bin" >/dev/null 2>&1 || true
  local target_lib="@rpath/MNN.framework/MNN"
  local old_lib
  old_lib=$(python3 - "$widgets_bin" "$target_lib" <<'PY'
import subprocess, sys
bin_path, target = sys.argv[1], sys.argv[2]
out = subprocess.check_output(["otool", "-L", bin_path], text=True)
libs = []
for line in out.splitlines()[1:]:
    s = line.strip()
    if not s:
        continue
    path = s.split(" (compatibility version", 1)[0].strip()
    if len(path) >= len(target) and path != target:
        libs.append(path)
preferred = "/System/Library/Frameworks/UIKit.framework/UIKit"
if preferred in libs:
    print(preferred)
elif libs:
    print(libs[0])
else:
    raise SystemExit("no linked dylib long enough to rewrite")
PY
)
  xcrun install_name_tool -change "$old_lib" "$target_lib" "$widgets_bin"
  otool -L "$widgets_bin" | grep -Fq -- "$target_lib"
}

mutate_g5a() {
  local _dir="$1"
  local clone="$2"
  rm -f "$clone/Products/Applications/EnviousWispr.app/Frameworks/MNN.framework/PrivacyInfo.xcprivacy"
}

mutate_g5b() {
  local _dir="$1"
  local clone="$2"
  local manifest="$clone/Products/Applications/EnviousWispr.app/PrivacyInfo.xcprivacy"
  python3 - "$manifest" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    data = plistlib.load(f)
api_types = data.get("NSPrivacyAccessedAPITypes", [])
filtered = [
    item for item in api_types
    if not (isinstance(item, dict) and item.get("NSPrivacyAccessedAPIType") == "NSPrivacyAccessedAPICategoryFileTimestamp")
]
if len(filtered) == len(api_types):
    raise SystemExit("NSPrivacyAccessedAPICategoryFileTimestamp was not present")
data["NSPrivacyAccessedAPITypes"] = filtered
with open(p, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
}

mutate_g5c() {
  local _dir="$1"
  local clone="$2"
  local manifest="$clone/Products/Applications/EnviousWispr.app/PrivacyInfo.xcprivacy"
  python3 - "$manifest" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    data = plistlib.load(f)
api_types = data.get("NSPrivacyAccessedAPITypes", [])
found_user_defaults = False
removed_ca92 = False
for item in api_types:
    if isinstance(item, dict) and item.get("NSPrivacyAccessedAPIType") == "NSPrivacyAccessedAPICategoryUserDefaults":
        found_user_defaults = True
        reasons = item.get("NSPrivacyAccessedAPITypeReasons", [])
        if "CA92.1" not in reasons:
            raise SystemExit("CA92.1 was not present in NSPrivacyAccessedAPICategoryUserDefaults")
        item["NSPrivacyAccessedAPITypeReasons"] = [r for r in reasons if r != "CA92.1"]
        removed_ca92 = True
if not found_user_defaults or not removed_ca92:
    raise SystemExit("NSPrivacyAccessedAPICategoryUserDefaults with CA92.1 was not present")
with open(p, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
}

mutate_g6a() {
  local _dir="$1"
  local clone="$2"
  local plist="$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprKeyboard.appex/Info.plist"
  python3 - "$plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    data = plistlib.load(f)
data.pop("NSMicrophoneUsageDescription", None)
with open(p, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
}

mutate_g6b() {
  local _dir="$1"
  local clone="$2"
  local plist="$clone/Products/Applications/EnviousWispr.app/Info.plist"
  python3 - "$plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    data = plistlib.load(f)
data["ITSAppUsesNonExemptEncryption"] = True
with open(p, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
}

mutate_g6c() {
  local _dir="$1"
  local clone="$2"
  rm -f "$clone/Products/Applications/EnviousWispr.app/Assets.car"
}

mutate_g7a() {
  local _dir="$1"
  local clone="$2"
  local plist="$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprKeyboard.appex/Info.plist"
  python3 - "$plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    data = plistlib.load(f)
data["CFBundleVersion"] = "99998" if data.get("CFBundleVersion") == "99999" else "99999"
with open(p, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
}

mutate_g7b() {
  local _dir="$1"
  local clone="$2"
  local plist="$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprWidgets.appex/Info.plist"
  python3 - "$plist" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, "rb") as f:
    data = plistlib.load(f)
data["MinimumOSVersion"] = "18.0"
with open(p, "wb") as f:
    plistlib.dump(data, f, fmt=plistlib.FMT_XML)
PY
}

mutate_g8a() {
  local dir="$1"
  local clone="$2"
  local mut_kb_ent="$dir/keyboard-missing-group.entitlements"
  write_entitlements_plist "$mut_kb_ent" 0
  CASE_VERIFY_ARGS_OVERRIDE=1
  CASE_VERIFY_ARGS=(
    "--verify-only" "$clone"
    "--entitlements-app" "$app_ent"
    "--entitlements-keyboard" "$mut_kb_ent"
    "--entitlements-widgets" "$widgets_ent"
  )
}

# Without the shared folder the voice note widget would never show a note.
mutate_g8d() {
  local dir="$1"
  local clone="$2"
  local mut_widgets_ent="$dir/widgets-missing-group.entitlements"
  write_entitlements_plist "$mut_widgets_ent" 0
  CASE_VERIFY_ARGS_OVERRIDE=1
  CASE_VERIFY_ARGS=(
    "--verify-only" "$clone"
    "--entitlements-app" "$app_ent"
    "--entitlements-keyboard" "$kb_ent"
    "--entitlements-widgets" "$mut_widgets_ent"
  )
}

mutate_g8b() {
  local _dir="$1"
  local clone="$2"
  local app_bundle="$clone/Products/Applications/EnviousWispr.app"
  codesign --remove-signature "$app_bundle/PlugIns/EnviousWisprKeyboard.appex" >/dev/null 2>&1 || true
  codesign --remove-signature "$app_bundle/PlugIns/EnviousWisprWidgets.appex" >/dev/null 2>&1 || true
  codesign --remove-signature "$app_bundle" >/dev/null 2>&1 || true
  CASE_VERIFY_ARGS_OVERRIDE=1
  CASE_VERIFY_ARGS=("--verify-only" "$clone" "--signed")
}

mutate_g8c() {
  local _dir="$1"
  local clone="$2"
  CASE_VERIFY_ARGS_OVERRIDE=1
  CASE_VERIFY_ARGS=("--verify-only" "$clone")
}

mutate_g9a() {
  local _dir="$1"
  local clone="$2"
  rm -rf "$clone/dSYMs/EnviousWisprWidgets.appex.dSYM"
}

mutate_g9b() {
  local _dir="$1"
  local clone="$2"
  rm -rf "$clone/dSYMs/EnviousWispr.app.dSYM"
  cp -c -R "$clone/dSYMs/EnviousWisprKeyboard.appex.dSYM" "$clone/dSYMs/EnviousWispr.app.dSYM"
}

mutate_g9c() {
  local _dir="$1"
  local clone="$2"
  rm -rf "$clone/dSYMs/MNN.framework.dSYM"
}

mutate_g9d() {
  local _dir="$1"
  local clone="$2"
  rm -rf "$clone/dSYMs/MNN.framework.dSYM"
  cp -c -R "$clone/dSYMs/EnviousWispr.app.dSYM" "$clone/dSYMs/MNN.framework.dSYM"
}

mutate_g10a() {
  local _dir="$1"
  local clone="$2"
  plutil -insert TesterKey -string planted \
    "$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprKeyboard.appex/Info.plist"
}

mutate_g10b() {
  local _dir="$1"
  local clone="$2"
  printf 'TesterOutbox\0' >>"$clone/Products/Applications/EnviousWispr.app/EnviousWispr"
}

# Crash reporting that got into the keyboard.
mutate_g10d() {
  local _dir="$1"
  local clone="$2"
  printf 'SentrySDK\0' >>"$clone/Products/Applications/EnviousWispr.app/PlugIns/EnviousWisprKeyboard.appex/EnviousWisprKeyboard"
}

# An App Store archive taken for a tester build.
mutate_g10c() {
  local _dir="$1"
  local clone="$2"
  CASE_VERIFY_ARGS_OVERRIDE=1
  CASE_VERIFY_ARGS=(
    "--tester" "--verify-only" "$clone"
    "--entitlements-app" "$app_ent"
    "--entitlements-keyboard" "$kb_ent"
    "--entitlements-widgets" "$widgets_ent"
  )
}

# Runs the real export, which cannot sign these archives, and reads the options it gave Xcode. The
# ones it was given say the opposite, so leaving them as they were would fail too.
check_export() {
  local case_id="$1" expected="$2" mutate_fn="$3"
  local case_dir="$tmp_root/case-$case_id" clone found opposite=YES
  [ "$expected" = false ] || opposite=NO
  clone="$(clone_archive "$case_dir")"
  "$mutate_fn" "$case_dir" "$clone"
  plutil -create xml1 "$case_dir/given.plist"
  plutil -insert method -string app-store-connect "$case_dir/given.plist"
  plutil -insert signingStyle -string manual "$case_dir/given.plist"
  plutil -insert testFlightInternalTestingOnly -bool "$opposite" "$case_dir/given.plist"
  "$script_dir/export-archive.sh" "$clone" "$case_dir/given.plist" "$case_dir/out" >/dev/null 2>&1 || true
  found=$(plutil -extract testFlightInternalTestingOnly raw "$case_dir/out/ExportOptions.plist") || true
  if [ "$found" = "$expected" ]; then
    record_pass "$case_id" "testFlightInternalTestingOnly is $expected"
  else
    record_fail "$case_id" "testFlightInternalTestingOnly is '$found', expected $expected"
  fi
  rm -rf "$case_dir"
}

run_negative_case "G1"  "FAIL [G1]" mutate_g1
run_negative_case "G2a" "FAIL [G2]" mutate_g2a
run_negative_case "G2b" "FAIL [G2]" mutate_g2b
run_negative_case "G3"  "FAIL [G3]" mutate_g3
run_negative_case "G4a" "FAIL [G4]" mutate_g4a
run_negative_case "G4b" "FAIL [G4]" mutate_g4b
run_negative_case "G5a" "FAIL [G5]" mutate_g5a
run_negative_case "G5b" "FAIL [G5]" mutate_g5b
run_negative_case "G5c" "FAIL [G5]" mutate_g5c "CA92.1"
run_negative_case "G6a" "FAIL [G6]" mutate_g6a
run_negative_case "G6b" "FAIL [G6]" mutate_g6b
run_negative_case "G6c" "FAIL [G6]" mutate_g6c
run_negative_case "G7a" "FAIL [G7]" mutate_g7a
run_negative_case "G7b" "FAIL [G7]" mutate_g7b
run_negative_case "G8a" "FAIL [G8]" mutate_g8a
run_negative_case "G8b" "FAIL [G8]" mutate_g8b
run_negative_case "G8c" "FAIL [G8]" mutate_g8c "G8 NOT VERIFIED: unsigned archive"
run_negative_case "G8d" "FAIL [G8]" mutate_g8d "EnviousWisprWidgets entitlements missing"
run_negative_case "G9a" "FAIL [G9]" mutate_g9a
run_negative_case "G9b" "FAIL [G9]" mutate_g9b
run_negative_case "G9c" "FAIL [G9]" mutate_g9c "MNN.framework.dSYM"
run_negative_case "G9d" "FAIL [G9]" mutate_g9d "MNN.framework UUID"
run_negative_case "G10a" "FAIL [G10]" mutate_g10a "TesterKey"
run_negative_case "G10b" "FAIL [G10]" mutate_g10b "TesterOutbox"
run_negative_case "G10c" "FAIL [G10]" mutate_g10c "has no tester code"
run_negative_case "G10d" "FAIL [G10]" mutate_g10d "contains crash reporting"

# A Sentry address without its key: refused before anything is built.
if out="$(TUIST_TESTER_URL=https://example.com TUIST_TESTER_KEY=k \
  TUIST_TESTER_CRASHES_URL=https://o1.ingest.us.sentry.io/api/2/envelope/ \
  "$repo_root/scripts/archive.sh" --tester --build 1 --output "$tmp_root/never.xcarchive" 2>&1)"; then
  record_fail "CRASHES_URL" "a wrong Sentry address was accepted"
elif [[ "$out" == *"the DSN of the Sentry project"* ]]; then
  record_pass "CRASHES_URL" "a wrong Sentry address is refused"
else
  record_fail "CRASHES_URL" "failed for another reason: ${out:0:200}"
fi

check_export "EXPORTa" false true
check_export "EXPORTb" true mutate_g10a
check_export "EXPORTc" true mutate_g10b
check_export "EXPORTd" true mutate_g10d

echo ""
echo "Archive gate tests: $passed_cases/$total_cases passed, $failed_cases failed."
((failed_cases == 0)) || exit 1
