#!/bin/bash
# build.sh PET.png OUTPUT_DIRECTORY  or  build.sh --external OUTPUT_DIRECTORY
set -euo pipefail
if [[ $# != 2 ]]; then
    echo "Usage: $0 IMAGE.png|--external OUTPUT_DIRECTORY" >&2
    exit 2
fi
if [[ $(/usr/bin/uname -s) != Darwin ]]; then
    echo "Build with the Xcode command-line tools on macOS." >&2
    exit 2
fi
asset=$1
outdir=$2
srcdir=$(CDPATH= cd "$(dirname "$0")" && pwd -P)
if [[ $asset != --external && ! -f $asset ]]; then
    echo "Provide an existing PNG or --external" >&2
    exit 2
fi
mkdir -p "$outdir"
outdir=$(CDPATH= cd "$outdir" && pwd -P)
if [[ -e "$outdir/Naiwa.app" || -e "$outdir/Naiwa-Mac.zip" ]]; then
    echo "Choose an output directory without an existing Naiwa.app or Naiwa-Mac.zip." >&2
    exit 2
fi
work=$(/usr/bin/mktemp -d "$outdir/.naiwa-build.XXXXXXXX")
trap '/bin/rm -rf "$work"' EXIT
app="$work/Naiwa.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Naiwa</string>
  <key>CFBundleIdentifier</key><string>app.naiwawardrobe.bellylaugh</string>
  <key>CFBundleName</key><string>Naiwa</string>
  <key>CFBundleDisplayName</key><string>奶蛙桌宠</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>CFBundleShortVersionString</key><string>3.0</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/bin/plutil -lint "$contents/Info.plist" >/dev/null
if [[ $asset != --external ]]; then
    /bin/cp "$asset" "$contents/Resources/pet.png"
    if [[ -d "$(dirname "$asset")/Naiwa-Laugh" ]]; then
        /usr/bin/ditto "$(dirname "$asset")/Naiwa-Laugh" "$contents/Resources/Naiwa-Laugh"
    fi
fi
/usr/bin/xcrun --sdk macosx clang -arch arm64 -arch x86_64 -mmacosx-version-min=11.0 -O2 -fobjc-arc -fblocks \
    -framework AppKit -framework Foundation -framework CoreGraphics -framework ImageIO -framework QuartzCore \
    "$srcdir/Pet.m" -o "$contents/MacOS/Naiwa"
/bin/chmod 755 "$contents/MacOS/Naiwa"
/usr/bin/lipo "$contents/MacOS/Naiwa" -verify_arch arm64 x86_64
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict --verbose=2 "$app"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$work/Naiwa-Mac.zip"
/bin/mv "$app" "$outdir/Naiwa.app"
/bin/mv "$work/Naiwa-Mac.zip" "$outdir/Naiwa-Mac.zip"
printf '%s\n' "$outdir/Naiwa.app" "$outdir/Naiwa-Mac.zip"
