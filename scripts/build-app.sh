#!/bin/zsh
# Builds "Motu M4 Console.app" with the Command Line Tools only (no Xcode needed).
#   scripts/build-app.sh                         -> build/Motu M4 Console.app
#   scripts/build-app.sh --install               -> also copies it to /Applications
#   scripts/build-app.sh --motu-icon [--install] -> personal build with the M Series icon
#                                                   taken from your installed MOTU driver app
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Motu M4 Console.app"
INSTALL=0; MOTU_ICON=0
for arg in "$@"; do
    case $arg in
        --install) INSTALL=1 ;;
        --motu-icon) MOTU_ICON=1 ;;
        *) echo "unknown option: $arg"; exit 1 ;;
    esac
done
mkdir -p build

echo "• compiling"
swiftc -O -parse-as-library -target arm64-apple-macosx14.0 -swift-version 5 \
    Sources/M4Console/*.swift -o build/M4Console

echo "• icon"
# Default: our own fader icon. --motu-icon uses the M Series icon from the locally
# installed MOTU driver app (MOTU artwork: for personal builds only, never committed).
if [[ $MOTU_ICON == 1 ]] && swift scripts/extract-motu-assets.swift build >/dev/null 2>&1; then
    SRC=build/motu_icon_1024.png
    echo "  M Series icon from the MOTU driver app"
else
    swift scripts/make-icon.swift build/icon_1024.png >/dev/null
    SRC=build/icon_1024.png
    echo "  fader icon"
fi
ICONSET=build/AppIcon.iconset
rm -rf $ICONSET && mkdir -p $ICONSET
for s in 16 32 128 256 512; do
    sips -z $s $s $SRC --out $ICONSET/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) $SRC --out $ICONSET/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns $ICONSET -o build/AppIcon.icns

echo "• bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/M4Console "$APP/Contents/MacOS/M4Console"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

if [[ $INSTALL == 1 ]]; then
    echo "• install"
    rm -rf "/Applications/Motu M4 Console.app"
    cp -R "$APP" /Applications/
    echo "  /Applications/Motu M4 Console.app"
fi
echo "ok: $APP"
