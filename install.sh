#!/bin/zsh
# Build, install to /Applications and apply the logo as a Finder custom icon.
set -euo pipefail
cd "$(dirname "$0")"

./build.sh
pkill -f "/Applications/YouTube.app/Contents/MacOS/YouTube" 2>/dev/null || true
rm -rf /Applications/YouTube.app
ditto dist/YouTube.app /Applications/YouTube.app
# Must run after signing: the custom icon file lives in the bundle root.
[[ -f logo.png ]] && swift seticon.swift /Applications/YouTube.app logo.png
touch /Applications/YouTube.app
killall Dock 2>/dev/null || true
open /Applications/YouTube.app
