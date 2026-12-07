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
  <key>CFBundleIdentifier</key><string>app.naiwawardrobe.live</string>
  <key>CFBundleName</key><string>Naiwa</string>
  <key>CFBundleDisplayName</key><string>奶蛙桌宠</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>7</string>
  <key>CFBundleShortVersionString</key><string>7.0</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>奶蛙穿搭</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Owner</string>
    <key>LSItemContentTypes</key><array><string>app.naiwawardrobe.outfit</string></array>
  </dict><dict>
    <key>CFBundleTypeName</key><string>奶蛙衣橱配对</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Owner</string>
    <key>LSItemContentTypes</key><array><string>app.naiwawardrobe.pair</string></array>
  </dict></array>
  <key>UTExportedTypeDeclarations</key><array><dict>
    <key>UTTypeIdentifier</key><string>app.naiwawardrobe.outfit</string>
    <key>UTTypeDescription</key><string>奶蛙穿搭</string>
    <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    <key>UTTypeTagSpecification</key><dict>
      <key>public.filename-extension</key><array><string>naiwa</string></array>
    </dict>
  </dict><dict>
    <key>UTTypeIdentifier</key><string>app.naiwawardrobe.pair</string>
    <key>UTTypeDescription</key><string>奶蛙衣橱配对</string>
    <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    <key>UTTypeTagSpecification</key><dict>
      <key>public.filename-extension</key><array><string>naiwapair</string></array>
    </dict>
  </dict></array>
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
sdk=$(/usr/bin/xcrun --sdk macosx --show-sdk-path)
for arch in arm64 x86_64; do
    obj="$work/$arch"
    mkdir -p "$obj"
    /usr/bin/xcrun swiftc -sdk "$sdk" -target "$arch-apple-macosx11.0" -swift-version 5 -O -parse-as-library \
        -module-name NaiwaRelayKit -emit-object -emit-objc-header -emit-objc-header-path "$obj/NaiwaRelay-Swift.h" \
        "$srcdir/NaiwaRelay.swift" -o "$obj/relay.o"
    /usr/bin/xcrun --sdk macosx clang -arch "$arch" -mmacosx-version-min=11.0 -O2 -fobjc-arc -fblocks \
        -fmodules -I "$obj" -c "$srcdir/Pet.m" -o "$obj/pet.o"
    /usr/bin/xcrun swiftc -sdk "$sdk" -target "$arch-apple-macosx11.0" "$obj/pet.o" "$obj/relay.o" \
        -framework AppKit -framework Foundation -framework CoreGraphics -framework ImageIO -framework QuartzCore \
        -framework CryptoKit -o "$obj/Naiwa"
done
/usr/bin/lipo -create "$work/arm64/Naiwa" "$work/x86_64/Naiwa" -output "$contents/MacOS/Naiwa"
/bin/chmod 755 "$contents/MacOS/Naiwa"
/usr/bin/lipo "$contents/MacOS/Naiwa" -verify_arch arm64 x86_64
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict --verbose=2 "$app"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$work/Naiwa-Mac.zip"
/bin/mv "$app" "$outdir/Naiwa.app"
/bin/mv "$work/Naiwa-Mac.zip" "$outdir/Naiwa-Mac.zip"
printf '%s\n' "$outdir/Naiwa.app" "$outdir/Naiwa-Mac.zip"
