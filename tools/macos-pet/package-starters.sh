#!/bin/bash
# Wrap the existing universal player with the three public starter outfits on macOS.
set -euo pipefail
if [[ $# != 1 ]]; then
    echo 'Usage: package-starters.sh OUTPUT_ZIP' >&2
    exit 2
fi
repo=$(CDPATH= cd "$(dirname "$0")/../.." && pwd -P)
scripts="$repo/skills/naiwa-wardrobe/scripts"
source="$scripts/starter-outfits"
output=$1
mkdir -p "$(dirname "$output")"
work=$(/usr/bin/mktemp -d "$(dirname "$output")/.naiwa-starters.XXXXXXXX")
trap '/bin/rm -rf "$work"' EXIT
app="$work/Naiwa.app"
/usr/bin/ditto -x -k "$scripts/viewer/naiwa-mac-app.zip" "$work"
/usr/bin/codesign --verify --strict "$app"
resources="$app/Contents/Resources/Outfits"
mkdir "$resources"
# The player's initial document sets the selection only on an empty wardrobe.
/bin/cp "$source/blue-shirt.naiwa" "$resources/Naiwa-Initial.naiwa"
/bin/cp "$source/black-dress.naiwa" "$source/nezha.naiwa" "$resources/"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/lipo "$app/Contents/MacOS/Naiwa" -verify_arch arm64 x86_64
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$work/standalone.zip"
/bin/mv "$work/standalone.zip" "$output"
/usr/bin/shasum -a 256 "$output"
