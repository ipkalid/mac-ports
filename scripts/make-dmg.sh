#!/bin/bash
# Builds build/mac-ports-<version>.dmg with MacPorts.app and an Applications shortcut.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-1.0.0}"
./scripts/bundle.sh "$VERSION"

STAGE=build/dmg
DMG="build/mac-ports-$VERSION.dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R build/MacPorts.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "mac-ports $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
echo "Built $DMG"
