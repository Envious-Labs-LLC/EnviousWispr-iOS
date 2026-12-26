#!/bin/bash
# Builds MNN, the engine that runs the on-device polish model, from one pinned commit, into
# Packages/EnviousWisprEG1/Frameworks/MNN.xcframework. No binary goes into git. Our own changes to
# MNN, none yet, go in scripts/mnn-patches/*.patch and are applied in name order.
# Usage: build-mnn.sh [--fetch] macos|simulator|device ...
# The source comes from the copy kept by an earlier run, or from MNN_SOURCE_DIR (a git checkout that
# holds the commit, only read). --fetch downloads that one commit from GitHub. Without any of these
# the script stops. Built engines are kept per Mac, so each is built once.
set -euo pipefail
cd "$(dirname "$0")/.."

commit=b6a32165e2855106b76852fba80793d58a829663
origin=https://github.com/alibaba/MNN.git
kept="${MNN_CACHE_DIR:-$HOME/Library/Caches/enviouswispr-ios/mnn}"
frameworks=Packages/EnviousWisprEG1/Frameworks

fetch=false
platforms=()
for argument in "$@"; do
  case $argument in
    --fetch) fetch=true ;;
    macos | simulator | device) platforms+=("$argument") ;;
    *)
      echo "usage: scripts/build-mnn.sh [--fetch] macos|simulator|device ..." >&2
      exit 2
      ;;
  esac
done
((${#platforms[@]})) || platforms=(macos)

source scripts/xcode-env.sh
shopt -s nullglob
patches=(scripts/mnn-patches/*.patch)
# A change to this script, to a patch or to Xcode builds the engine again, and remakes the
# prepared model.
key=$({
  cat scripts/build-mnn.sh ${patches[@]+"${patches[@]}"}
  echo "$EXPECTED_XCODE_BUILD" ${patches[@]+"${patches[@]}"}
} | shasum -a 256 | cut -c1-12)
built="$kept/build/$key"
work=$(mktemp -d "${TMPDIR:-/tmp}/mnn.XXXXXX")
trap 'rm -rf "$work"' EXIT

sdk_of() {
  case $1 in
    macos) echo macosx ;;
    simulator) echo iphonesimulator ;;
    device) echo iphoneos ;;
  esac
}

is_cached() {
  [ -d "$built/$1/MNN.framework" ] && { [ "$1" != device ] || [ -d "$built/$1/MNN.framework.dSYM" ]; }
}

# Leaves the pinned commit's files in $kept/source.
get_source() {
  local source="$kept/source/$commit"
  [ -d "$source" ] && return 0
  local from="${MNN_SOURCE_DIR:-}"
  if [ -z "$from" ]; then
    if ! $fetch; then
      echo "error: MNN's source is not on this Mac, and this script downloads only when asked." >&2
      echo "Run: scripts/build-mnn.sh --fetch ${platforms[*]}" >&2
      exit 1
    fi
    from="$work/clone"
    git init -q "$from"
    git -C "$from" fetch -q --depth 1 "$origin" "$commit"
    if [ "$(git -C "$from" rev-parse FETCH_HEAD)" != "$commit" ]; then
      echo "error: GitHub sent a different commit than $commit." >&2
      exit 1
    fi
  fi
  if ! git -C "$from" cat-file -e "$commit^{commit}" 2>/dev/null; then
    echo "error: $from does not hold MNN commit $commit." >&2
    exit 1
  fi
  mkdir -p "$work/source" "$kept/source"
  git -C "$from" archive --format=tar "$commit" | tar -x -C "$work/source"
  mv "$work/source" "$source" 2>/dev/null || [ -d "$source" ]
}

# Apple turns away an upload whose framework does not say why it calls what is on Apple's list.
# MNN calls stat and fstat, on files in the app's own folders (C617.1). Check a new pin with nm -u.
privacy_manifest() {
  cat <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>NSPrivacyTracking</key>
	<false/>
	<key>NSPrivacyTrackingDomains</key>
	<array/>
	<key>NSPrivacyCollectedDataTypes</key>
	<array/>
	<key>NSPrivacyAccessedAPITypes</key>
	<array>
		<dict>
			<key>NSPrivacyAccessedAPIType</key>
			<string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
			<key>NSPrivacyAccessedAPITypeReasons</key>
			<array>
				<string>C617.1</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
PLIST
}

build() {
  local platform=$1 sdk
  sdk=$(sdk_of "$1")
  command -v cmake >/dev/null || { echo "error: CMake is missing (brew install cmake)." >&2; exit 1; }
  get_source
  local source="$kept/source/$commit" tree="$work/$platform" generator=() system=() build_flags=() file
  if ((${#patches[@]})); then
    # Patched in a copy: the kept source stays as the commit has it.
    source="$work/patched"
    if [ ! -d "$source" ]; then
      cp -R "$kept/source/$commit" "$source"
      for file in "${patches[@]}"; do patch -p1 -s -d "$source" <"$file"; done
    fi
  fi
  command -v ninja >/dev/null && generator=(-G Ninja)
  if [ "$platform" != macos ]; then
    system=(-DCMAKE_SYSTEM_NAME=iOS -DCMAKE_SYSTEM_PROCESSOR=arm64 -DARCHS=arm64)
  fi
  if [ "$platform" = device ]; then
    build_flags=(
      "-DCMAKE_C_FLAGS_RELEASE=-O3 -DNDEBUG -g"
      "-DCMAKE_CXX_FLAGS_RELEASE=-O3 -DNDEBUG -g"
    )
  fi
  echo "== building MNN for $platform"
  cmake -S "$source" -B "$tree" ${generator[@]+"${generator[@]}"} \
    ${system[@]+"${system[@]}"} -DCMAKE_BUILD_TYPE=Release \
    ${build_flags[@]+"${build_flags[@]}"} \
    -DCMAKE_C_COMPILER="$(xcrun --sdk "$sdk" -f clang)" \
    -DCMAKE_CXX_COMPILER="$(xcrun --sdk "$sdk" -f clang++)" \
    -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DMNN_BUILD_SHARED_LIBS=ON -DMNN_SEP_BUILD=OFF -DMNN_AAPL_FMWK=ON -DMNN_BUILD_LLM=ON \
    -DMNN_BUILD_LLM_OMNI=OFF -DMNN_LOW_MEMORY=ON -DMNN_ARM82=ON -DMNN_SUPPORT_TRANSFORMER_FUSE=ON \
    -DMNN_METAL=OFF -DMNN_COREML=OFF -DMNN_OPENCL=OFF -DMNN_BUILD_TOOLS=OFF -DMNN_BUILD_DEMO=OFF \
    -DMNN_BUILD_TEST=OFF -DMNN_BUILD_BENCHMARK=OFF -DMNN_BUILD_CONVERTER=OFF -DMNN_BUILD_OPENCV=OFF \
    -DMNN_BUILD_DIFFUSION=OFF -DMNN_BUILD_AUDIO=OFF -DLLM_SUPPORT_HTTP_RESOURCE=OFF \
    -DMNN_LLM_BUILD_DEMO=OFF >"$work/$platform.configure.log" 2>&1 ||
    { tail -40 "$work/$platform.configure.log" >&2; exit 1; }
  cmake --build "$tree" --target MNN --parallel "$(sysctl -n hw.ncpu)" >"$work/$platform.log" 2>&1 ||
    { grep -E -A5 'error:' "$work/$platform.log" | head -60 >&2; exit 1; }

  local framework="$tree/MNN.framework" headers info manifest
  if [ "$platform" = macos ]; then
    headers="$framework/Versions/A/Headers" info="$framework/Versions/A/Resources/Info.plist"
    manifest="$framework/Versions/A/Resources/PrivacyInfo.xcprivacy"
  else
    headers="$framework/Headers" info="$framework/Info.plist"
    manifest="$framework/PrivacyInfo.xcprivacy"
    plutil -replace MinimumOSVersion -string 26.0 "$info"
    local supported=iPhoneOS
    [ "$platform" = simulator ] && supported=iPhoneSimulator
    plutil -replace CFBundleSupportedPlatforms -json "[\"$supported\"]" "$info"
  fi
  plutil -replace CFBundleName -string MNN "$info"
  privacy_manifest >"$manifest"
  plutil -lint -s "$manifest"
  # The engine names itself, so that a model prepared by another build of it is never read.
  echo "#define EG1_MNN_BUILD \"$key\"" >"$headers/EG1Build.h"
  if [ "$platform" = device ]; then
    xcrun dsymutil "$framework/MNN" -o "$tree/MNN.framework.dSYM"
    xcrun strip -x -S "$framework/MNN"
  fi
  mkdir -p "$built"
  local stage
  stage=$(mktemp -d "$built/.$platform.XXXXXX")
  mv "$framework" "$stage/MNN.framework"
  if [ "$platform" = device ]; then
    mv "$tree/MNN.framework.dSYM" "$stage/MNN.framework.dSYM"
  fi
  if [ -e "$built/$platform" ] && ! is_cached "$platform"; then
    rm -rf "$built/$platform"
  fi
  if is_cached "$platform"; then
    rm -rf "$stage"
  elif ! mv "$stage" "$built/$platform" 2>/dev/null; then
    rm -rf "$stage"
    is_cached "$platform"
  fi
}

for platform in "${platforms[@]}"; do
  is_cached "$platform" || build "$platform"
done

# One framework for every platform built so far, written again only when that list changes.
slices=()
have=$key
for platform in macos simulator device; do
  is_cached "$platform" || continue
  slices+=(-framework "$built/$platform/MNN.framework")
  if [ "$platform" = device ]; then
    slices+=(-debug-symbols "$(cd "$built/$platform" && pwd)/MNN.framework.dSYM")
  fi
  have+=" $platform"
done
if [ "$(cat "$frameworks/built" 2>/dev/null)" != "$have" ]; then
  rm -rf "$frameworks"
  mkdir -p "$frameworks"
  xcodebuild -create-xcframework "${slices[@]}" -output "$frameworks/MNN.xcframework" >/dev/null
  echo "$have" >"$frameworks/built"
fi
echo "MNN is ready in $frameworks ($have)"
