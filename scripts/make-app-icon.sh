#!/bin/bash
# Renders the app icon. The App Store refuses icons with an alpha channel, so the
# render passes through a format that has none.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rsvg-convert -w 1024 -h 1024 assets/app-icon/AppIcon.svg -o "$work/icon.png"
sips -s format bmp "$work/icon.png" --out "$work/icon.bmp" >/dev/null
sips -s format png "$work/icon.bmp" \
  --out App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png >/dev/null
sips -g hasAlpha -g pixelWidth App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
