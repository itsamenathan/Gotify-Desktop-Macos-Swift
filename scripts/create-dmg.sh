#!/bin/bash
set -euo pipefail
if [[ $# -ne 2 ]]; then
  printf 'Usage: %s <app bundle> <output.dmg>\n' "$0" >&2
  exit 1
fi
app=$1
output=$2
if [[ ! -d "$app/Contents" || "$output" != *.dmg ]]; then
  printf 'Provide an app bundle and a .dmg output path.\n' >&2
  exit 1
fi
staging=$(mktemp -d "${TMPDIR:-/tmp}/gotify-dmg.XXXXXXXX")
trap 'rm -rf "$staging"' EXIT
chmod 755 "$staging"
ditto "$app" "$staging/Gotify Desktop.app"
ln -s /Applications "$staging/Applications"
mkdir -p "$(dirname "$output")"
hdiutil create -volname 'Gotify Desktop' -srcfolder "$staging" -format UDZO -ov "$output"
