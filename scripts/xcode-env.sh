# Source this. Points Xcode's tools at the version this project is pinned to, or stops.
EXPECTED_XCODE_BUILD=27B52
pinned="$HOME/Developer/Toolchains.noindex/Xcode-27.2.app/Contents/Developer"
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "$pinned" ]; then export DEVELOPER_DIR="$pinned"; fi
found=$(xcodebuild -version | awk '/^Build version /{print $3}')
if [ "$found" != "$EXPECTED_XCODE_BUILD" ]; then
  echo "error: Xcode build $found is selected; this project is pinned to 27.2 ($EXPECTED_XCODE_BUILD)." >&2
  echo "Set DEVELOPER_DIR to that Xcode's Contents/Developer folder." >&2
  exit 1
fi
