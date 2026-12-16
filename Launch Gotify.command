#!/bin/bash
set -eu
cd "$(dirname "$0")"
if [ ! -x ".build/Gotify Desktop.app/Contents/MacOS/GotifyDesktop" ]; then
    scripts/build-app.sh release
fi
open ".build/Gotify Desktop.app"
