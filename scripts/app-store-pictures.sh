#!/bin/bash
# Generates all eight Direction B App Store screenshots from the real app in the iOS Simulator,
# frames them cleanly, verifies dimensions and opaque RGB (no alpha), and saves outside the repo.
#
# Usage:
#   scripts/app-store-pictures.sh [options]
#
# Options:
#   --out <dir>            Output folder (must be outside the git repository)
#   --devices <csv>        Comma-separated device models (default: "iPhone 17,iPhone 17 Pro Max")
#   --model-server <url>   Use an existing EG-1 mirror instead of the local cache server
#   --frame <script>       Custom framing script (default: scripts/frame-app-store-pictures.swift)
#   --no-frame             Capture raw screenshots only without running the framing step
#   --no-cache             Force refreshing the cached EG-1 files once onto this Mac
set -euo pipefail

caller_pwd=$(pwd -P)
script_dir=$(cd "$(dirname "$0")" && pwd -P)
repo_root=$(cd "$script_dir/.." && pwd -P)
catalog_script="$repo_root/scripts/frame-app-store-pictures.swift"

resolve_from_caller() {
  python3 -I -c 'import os, sys; print(os.path.realpath(os.path.join(sys.argv[1], sys.argv[2])))' \
    "$caller_pwd" "$1"
}

out_dir=""
devices_csv="iPhone 17,iPhone 17 Pro Max"
model_server=""
frame_script="$catalog_script"
no_frame=0
no_cache=0

while (($#)); do
  case "$1" in
    --out | --devices | --model-server | --frame)
      [[ $# -ge 2 && -n $2 ]] || { echo "error: $1 requires a value" >&2; exit 2; }
      case "$1" in
        --out) out_dir=$(resolve_from_caller "$2") ;;
        --devices) devices_csv=$2 ;;
        --model-server) model_server=$2 ;;
        --frame) frame_script=$(resolve_from_caller "$2") ;;
      esac
      shift 2
      ;;
    --no-frame) no_frame=1; shift ;;
    --no-cache) no_cache=1; shift ;;
    -h | --help)
      sed -n '2,14p' "$0"
      exit 0
      ;;
    *) echo "error: unknown argument '$1'" >&2; exit 2 ;;
  esac
done

cd "$repo_root"
source scripts/xcode-env.sh

if [[ -z $out_dir ]]; then
  if [[ -x $HOME/.claude/bin/artifact ]]; then
    out_dir=$("$HOME/.claude/bin/artifact" new ew-ios-appstore-pictures)/pictures
  else
    echo "error: pass --out <dir> outside the repository" >&2
    exit 2
  fi
fi

out_abs=$(python3 -I -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$out_dir")
case "$out_abs/" in
  "$repo_root/"*)
    echo "error: output directory must stay outside the repository ($repo_root)" >&2
    exit 2
    ;;
esac
mkdir -p "$out_abs"

if [[ $no_frame -eq 0 && ! -f $frame_script ]]; then
  echo "error: frame script '$frame_script' not found" >&2
  exit 2
fi

expected_size_for_device() {
  case "$1" in
    "iPhone 17" | "iPhone 17 Pro" | "iPhone 16 Pro")
      echo "1206x2622" ;;
    "iPhone 17 Pro Max" | "iPhone 16 Pro Max")
      echo "1320x2868" ;;
    "iPhone Air")
      echo "1260x2736" ;;
    "iPhone 16 Plus" | "iPhone 15 Plus" | "iPhone 15 Pro Max")
      echo "1290x2796" ;;
    *)
      echo "error: unknown expected App Store pixel size for '$1'" >&2
      return 1
      ;;
  esac
}

slug_for_device() {
  printf '%s' "$1" | tr '[:upper:] ' '[:lower:]-' | tr -cd 'a-z0-9-'
}

eg1_cache_dir="$HOME/Library/Caches/enviouswispr-ios/eg1-store"
revision="eg1-micro-1.0-g3d-mnn-b32"
ensure_eg1_cache() {
  local dir="$eg1_cache_dir/$revision"
  mkdir -p "$dir"
  local specs=(
    "config.json:062163f9685988f05c5c56c7a5e5883b15027fff74cd3020614d06addca54e74"
    "llm_config.json:849428542b980b4b031fd8861ecdb1c5af749e6fc74173a3bdc19f584a700340"
    "llm.mnn:1f11f3f9e8ff0cfd6f70b01a4eaa26cff3d243a24937a26652834a8fa5e588ab"
    "llm.mnn.weight:ac5614feae191a289706930c62775087954dff30f91b0e87b6f812b74251e6af"
    "tokenizer.mtok:bdf181ec543983404765394d682a25ecb95360172fa7e91b1a2573e0b632c34b"
  )
  for entry in "${specs[@]}"; do
    local name="${entry%%:*}" want="${entry##*:}"
    local path="$dir/$name"
    local have=""
    [[ -f $path ]] && have=$(shasum -a 256 "$path" | awk '{print $1}')
    if [[ $no_cache -eq 1 || $have != "$want" ]]; then
      echo "== Downloading $name once into Mac cache ($dir)"
      curl -fSL --retry 3 "https://models.enviouswispr.com/eg1/$revision/$name" -o "$path.part"
      local got
      got=$(shasum -a 256 "$path.part" | awk '{print $1}')
      if [[ $got != "$want" ]]; then
        rm -f "$path.part"
        echo "error: SHA-256 mismatch on $name (got $got, expected $want)" >&2
        exit 1
      fi
      mv "$path.part" "$path"
    fi
  done
}

server_pid=""
active_device=""
cleanup() {
  if [[ -n $server_pid ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  if [[ -n $active_device ]]; then
    xcrun simctl shutdown "$active_device" 2>/dev/null || true
    xcrun simctl delete "$active_device" 2>/dev/null || true
  fi
}
trap cleanup EXIT

start_local_model_server() {
  ensure_eg1_cache
  local port_file="$out_abs/.model-server-port"
  rm -f "$port_file"
  python3 -I - "$eg1_cache_dir" "$port_file" <<'PY' &
import functools, http.server, os, re, sys

root, port_file = sys.argv[1], sys.argv[2]

class RangeHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

    def send_head(self):
        path = self.translate_path(self.path)
        if not os.path.isfile(path):
            return super().send_head()
        size = os.path.getsize(path)
        range_hdr = self.headers.get("Range")
        if not range_hdr:
            return super().send_head()
        m = re.match(r"bytes=(\d+)-(\d*)", range_hdr)
        if not m:
            return super().send_head()
        start = int(m.group(1))
        end = int(m.group(2)) if m.group(2) else size - 1
        end = min(end, size - 1)
        if start > end or start >= size:
            self.send_error(416, "Requested Range Not Satisfiable")
            return None
        f = open(path, "rb")
        f.seek(start)
        self.send_response(206)
        self.send_header("Content-type", "application/octet-stream")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Content-Length", str(end - start + 1))
        self.end_headers()
        return _RangeFile(f, end - start + 1)

class _RangeFile:
    def __init__(self, f, remaining):
        self.f = f
        self.remaining = remaining
    def read(self, n=-1):
        if self.remaining <= 0:
            return b""
        to_read = self.remaining if n < 0 else min(n, self.remaining)
        data = self.f.read(to_read)
        self.remaining -= len(data)
        return data
    def close(self):
        self.f.close()

handler = functools.partial(RangeHandler, directory=root)
httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
with open(port_file, "w") as out:
    out.write(str(httpd.server_address[1]))
httpd.serve_forever()
PY
  server_pid=$!
  for _ in {1..50}; do
    [[ -s $port_file ]] && break
    sleep 0.1
  done
  if [[ ! -s $port_file ]]; then
    echo "error: failed to start local model mirror" >&2
    exit 1
  fi
  local port
  port=$(cat "$port_file")
  rm -f "$port_file"
  model_server="http://127.0.0.1:$port"
  echo "== Serving cached EG-1 mirror at $model_server"
}

if [[ -z $model_server ]]; then
  start_local_model_server
fi

run_xcode() {
  if [[ -x $HOME/.claude/bin/ios-slot ]]; then
    "$HOME/.claude/bin/ios-slot" xcodebuild "$@"
  else
    xcodebuild "$@"
  fi
}

echo "== Building EnviousWispr & EnviousWisprAppStorePictures (Debug)"
scripts/build-mnn.sh simulator
tuist generate --no-open
run_xcode -workspace EnviousWispr.xcworkspace -scheme EnviousWisprAppStorePictures \
  -destination "generic/platform=iOS Simulator" -derivedDataPath .derivedData build-for-testing

picture_names=()
while IFS= read -r file_name; do
  [[ -n $file_name ]] && picture_names+=("$file_name")
done < <(swift "$catalog_script" --list-files)
if [[ ${#picture_names[@]} -ne 8 ]]; then
  echo "error: expected 8 screenshot names from $catalog_script, got ${#picture_names[@]}" >&2
  exit 1
fi

strip_alpha_in_place() {
  local dir=$1
  swift - "$dir" "${picture_names[@]}" <<'SWIFT'
import AppKit
import Foundation

let args = CommandLine.arguments
let dir = args[1]
for name in args.dropFirst(2) {
  let path = (dir as NSString).appendingPathComponent(name)
  let url = URL(fileURLWithPath: path)
  guard let image = NSImage(contentsOf: url),
        let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("error: missing or unreadable PNG at \(path)\n", stderr)
    exit(1)
  }
  let w = cg.width
  let h = cg.height
  let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  let info = CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
  guard let ctx = CGContext(
    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
    space: space, bitmapInfo: info) else {
    fputs("error: could not allocate RGB context for \(path)\n", stderr)
    exit(1)
  }
  ctx.setFillColor(CGColor.black)
  ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
  ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
  guard let opaque = ctx.makeImage() else {
    fputs("error: could not finalize opaque image for \(path)\n", stderr)
    exit(1)
  }
  let rep = NSBitmapImageRep(cgImage: opaque)
  guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("error: PNG encoding failed for \(path)\n", stderr)
    exit(1)
  }
  try png.write(to: url, options: .atomic)
}
SWIFT
}

verify_png_folder() {
  local dir=$1 expected_w=$2 expected_h=$3 label=$4
  for name in "${picture_names[@]}"; do
    local p="$dir/$name"
    local w h alpha
    if [[ ! -f $p ]]; then
      echo "error: missing $label image $p" >&2
      exit 1
    fi
    w=$(sips -g pixelWidth "$p" | awk '/pixelWidth:/ {print $2}')
    h=$(sips -g pixelHeight "$p" | awk '/pixelHeight:/ {print $2}')
    alpha=$(sips -g hasAlpha "$p" | awk '/hasAlpha:/ {print $2}')
    if [[ $w != "$expected_w" || $h != "$expected_h" || $alpha != "no" ]]; then
      echo "error: $label $p invalid (${w}x${h}, hasAlpha=${alpha}; expected ${expected_w}x${expected_h}, hasAlpha=no)" >&2
      exit 1
    fi
  done
  echo "== Verified 8 $label PNGs (${expected_w}x${expected_h}, hasAlpha=no) in $dir"
}

write_manifest() {
  local dir=$1 device=$2 size=$3
  swift "$catalog_script" --manifest "$device" "$size" > "$dir/manifest.json"
}

# Keeps PosterBoard alive (unlike scripts/boot-simulator.sh) so Lock Screen #05 shows lit wallpaper.
boot_for_pictures() {
  local device=$1
  xcrun simctl bootstatus "$device" -b >/dev/null
  xcrun simctl spawn "$device" launchctl bootout \
    "user/$(id -u)/com.apple.managedappdistributiond" 2>/dev/null || true
  for _ in {1..20}; do
    local start=$SECONDS
    if xcrun simctl launch --terminate-running-process "$device" com.apple.Preferences >/dev/null; then
      echo "== Settings started in $((SECONDS - start)) s"
      ((SECONDS - start >= 5)) || break
    fi
  done
  xcrun simctl terminate "$device" com.apple.Preferences || true
}

spread_history_timestamps() {
  local device=$1
  local container
  container=$(xcrun simctl get_app_container "$device" com.enviouswispr.ios group.com.enviouswispr.ios)
  python3 -I - "$container/Dictations/delivered" <<'PY'
import datetime, glob, json, os, sys, tempfile

delivered_dir = sys.argv[1]
paths = sorted(glob.glob(os.path.join(delivered_dir, "*.json")))
if not paths:
    sys.exit(f"error: no delivered dictation records found in {delivered_dir}")

records = []
for p in paths:
    with open(p, "r", encoding="utf-8") as f:
        records.append((p, json.load(f)))

records.sort(key=lambda pair: (-pair[1]["createdAt"], pair[1]["id"]))

apple_epoch_offset = 978307200.0
now_local = datetime.datetime.now().astimezone()
tz = now_local.tzinfo
today = now_local.date()
yesterday = today - datetime.timedelta(days=1)

slots = [
    datetime.datetime.combine(today, datetime.time(9, 34), tzinfo=tz),
    datetime.datetime.combine(today, datetime.time(8, 52), tzinfo=tz),
    datetime.datetime.combine(today, datetime.time(8, 15), tzinfo=tz),
    datetime.datetime.combine(yesterday, datetime.time(18, 18), tzinfo=tz),
    datetime.datetime.combine(yesterday, datetime.time(14, 40), tzinfo=tz),
]

for idx, (path, rec) in enumerate(records):
    dt = slots[idx] if idx < len(slots) else slots[-1] - datetime.timedelta(hours=(idx - len(slots) + 1))
    apple_ts = dt.timestamp() - apple_epoch_offset
    rec["createdAt"] = apple_ts
    rec["updatedAt"] = apple_ts
    rec["heartbeatAt"] = apple_ts
    fd, tmp_path = tempfile.mkstemp(prefix=".spread-", suffix=".json", dir=os.path.dirname(path))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as out:
            json.dump(rec, out, indent=2, sort_keys=True)
            out.write("\n")
        os.replace(tmp_path, path)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise

print(f"== Spread timestamps across {len(records)} delivered History records")
PY
}

IFS=',' read -r -a devices <<< "$devices_csv"
for raw_device in "${devices[@]}"; do
  device=$(printf '%s' "$raw_device" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')
  [[ -n $device ]] || continue
  expected=$(expected_size_for_device "$device")
  expected_w="${expected%%x*}"
  expected_h="${expected##*x}"
  slug=$(slug_for_device "$device")
  size_dir="$out_abs/${slug}-${expected}"
  raw_dir="$size_dir/raw"
  raw_stage="$size_dir/.raw-staging"
  framed_dir="$size_dir/framed"
  framed_stage="$size_dir/.framed-staging"
  rm -rf "$raw_stage" "$framed_stage"
  mkdir -p "$raw_stage"

  echo "== Preparing clean simulator for $device ($expected)"
  active_device=$(scripts/new-simulator.sh "EnviousWispr Store Pictures $device" "$device")
  boot_for_pictures "$active_device"
  sep_offset=$(date -j -f "%Y-%m-%d" "2026-09-12" +%z)
  iso_z=$(date -u -j -f "%Y-%m-%d %H:%M:%S %z" "2026-09-12 09:41:00 $sep_offset" +"%Y-%m-%dT%H:%M:%S.000Z")
  status_set=0
  for sb_time in "$iso_z" "9:41"; do
    if xcrun simctl status_bar "$active_device" override \
      --time "$sb_time" --dataNetwork wifi --wifiMode active --wifiBars 3 \
      --cellularMode active --cellularBars 4 --operatorName "" \
      --batteryState discharging --batteryLevel 100 2>/dev/null; then
      echo "== Status bar time override accepted: $sb_time"
      status_set=1
      break
    fi
  done
  if [[ $status_set -eq 0 ]]; then
    echo "error: failed to override status bar on $device" >&2
    exit 1
  fi

  echo "== Capturing Light screenshots (phase 1) on $device"
  xcrun simctl ui "$active_device" appearance light
  TEST_RUNNER_ENVIOUSWISPR_PICTURES_DIR="$raw_stage" \
  TEST_RUNNER_ENVIOUSWISPR_MODEL_SERVER="$model_server" \
    run_xcode -workspace EnviousWispr.xcworkspace -scheme EnviousWisprAppStorePictures \
      -destination "platform=iOS Simulator,id=$active_device" -derivedDataPath .derivedData \
      -parallel-testing-enabled NO \
      -only-testing:EnviousWisprAppStorePictures/AppStorePictures/testLight01SetupAndSeed \
      test-without-building

  spread_history_timestamps "$active_device"

  echo "== Capturing Light screenshots (phase 2) on $device"
  TEST_RUNNER_ENVIOUSWISPR_PICTURES_DIR="$raw_stage" \
  TEST_RUNNER_ENVIOUSWISPR_MODEL_SERVER="$model_server" \
    run_xcode -workspace EnviousWispr.xcworkspace -scheme EnviousWisprAppStorePictures \
      -destination "platform=iOS Simulator,id=$active_device" -derivedDataPath .derivedData \
      -parallel-testing-enabled NO \
      -only-testing:EnviousWisprAppStorePictures/AppStorePictures/testLight02HistoryAndRemaining \
      test-without-building

  echo "== Capturing Dark screenshot on $device"
  xcrun simctl ui "$active_device" appearance dark
  TEST_RUNNER_ENVIOUSWISPR_PICTURES_DIR="$raw_stage" \
  TEST_RUNNER_ENVIOUSWISPR_MODEL_SERVER="$model_server" \
    run_xcode -workspace EnviousWispr.xcworkspace -scheme EnviousWisprAppStorePictures \
      -destination "platform=iOS Simulator,id=$active_device" -derivedDataPath .derivedData \
      -parallel-testing-enabled NO \
      -only-testing:EnviousWisprAppStorePictures/AppStorePictures/testDarkPictures \
      test-without-building

  strip_alpha_in_place "$raw_stage"
  verify_png_folder "$raw_stage" "$expected_w" "$expected_h" "raw"
  rm -rf "$raw_dir"
  mv "$raw_stage" "$raw_dir"
  write_manifest "$size_dir" "$device" "$expected"

  if [[ $no_frame -eq 0 ]]; then
    mkdir -p "$framed_stage"
    echo "== Framing Direction B screenshots for $device"
    if [[ $frame_script == *.swift ]]; then
      swift "$frame_script" "$raw_dir" "$framed_stage" \
        "$repo_root/App/Resources/Look/PlusJakartaSans-Bold.ttf" "$expected_w" "$expected_h"
    else
      "$frame_script" "$raw_dir" "$framed_stage" \
        "$repo_root/App/Resources/Look/PlusJakartaSans-Bold.ttf" "$expected_w" "$expected_h"
    fi
    verify_png_folder "$framed_stage" "$expected_w" "$expected_h" "framed"
    rm -rf "$framed_dir"
    mv "$framed_stage" "$framed_dir"
  fi

  xcrun simctl shutdown "$active_device" 2>/dev/null || true
  xcrun simctl delete "$active_device" 2>/dev/null || true
  active_device=""
  echo "== Completed $device screenshots in $size_dir"
done

echo "DONE_APP_STORE_PICTURES out=$out_abs"
