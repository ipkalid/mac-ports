#!/bin/bash
# Builds MacPorts.app into ./build (and copies it to /Applications with --install).
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/MacPorts.app
INSTALL=no
VERSION=1.0.0
for a in "$@"; do
  case "$a" in
    --install) INSTALL=yes ;;
    *) VERSION="$a" ;;
  esac
done
swift build -c release
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/MacPorts "$APP/Contents/MacOS/MacPorts"

if [ ! -f Resources/AppIcon.icns ]; then
  swift scripts/make-icon.swift build
  iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>mac-ports</string>
  <key>CFBundleDisplayName</key><string>mac-ports</string>
  <key>CFBundleIdentifier</key><string>com.kalid.mac-ports</string>
  <key>CFBundleExecutable</key><string>MacPorts</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP"

if [ "$INSTALL" = yes ]; then
  pkill -x MacPorts 2>/dev/null || true
  rm -rf /Applications/MacPorts.app
  cp -R "$APP" /Applications/
  echo "Installed /Applications/MacPorts.app"
fi
