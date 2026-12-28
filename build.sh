#!/bin/sh
# Builds .build/Tempinator.app (native SwiftUI), builds AppIcon.icns from docs/icon.png if present,
# signs locally, and updates ~/Applications/Tempinator.app if already installed.
set -euo pipefail
cd "$(dirname "$0")"

if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi

if pgrep -x Tempinator >/dev/null 2>&1; then
    osascript -e 'tell application "Tempinator" to quit' 2>/dev/null || killall Tempinator 2>/dev/null || true
    sleep 0.5
fi

# Generate AppIcon.icns from docs/icon.png inside .build/
ICNS=".build/AppIcon.icns"
if [ -f docs/icon.png ]; then
    ICONSET=".build/AppIcon.iconset"
    rm -rf "$ICONSET" && mkdir -p "$ICONSET"
    for sz in 16 32 128 256 512; do
        sips -z "$sz" "$sz" docs/icon.png --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
        dbl=$((sz * 2))
        sips -z "$dbl" "$dbl" docs/icon.png --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$ICNS"
    rm -rf "$ICONSET"
fi

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Tempinator"

APP=".build/Tempinator.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Tempinator"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f "$ICNS" ]; then
    cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"
fi

SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
codesign --force --sign "$SIGN_IDENTITY" "$APP"
codesign --verify "$APP"
echo "OK: $(pwd)/$APP"

if [ -d "$HOME/Applications/Tempinator.app" ] || [ "${INSTALL:-0}" = "1" ]; then
    mkdir -p "$HOME/Applications"
    rm -rf "$HOME/Applications/Tempinator.app"
    ditto "$APP" "$HOME/Applications/Tempinator.app"
    mdimport "$HOME/Applications/Tempinator.app" 2>/dev/null || true
    echo "OK: $HOME/Applications/Tempinator.app"
fi
