#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-debug}
case "$mode" in
  debug|release) ;;
  *) printf 'Usage: %s [debug|release]\n' "$0" >&2; exit 1 ;;
esac
swift build -c "$mode" --arch arm64
bin_path=$(swift build -c "$mode" --arch arm64 --show-bin-path)
app_path="$PWD/.build/Gotify Swift Dev.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
cp Resources/Info.plist "$app_path/Contents/Info.plist"
cp Resources/AppIcon.icns "$app_path/Contents/Resources/AppIcon.icns"
cp "$bin_path/GotifyDesktop" "$app_path/Contents/MacOS/GotifyDesktop"
cp Resources/tray-*.png Resources/Gotify.png "$app_path/Contents/Resources/"
codesign --force --deep --sign "${GOTIFY_SIGNING_IDENTITY:--}" "$app_path" >/dev/null
printf '%s\n' "$app_path"
