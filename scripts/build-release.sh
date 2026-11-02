#!/bin/bash
# Builds a Release Bobnevis.app (ad-hoc signed unless Config/Local.xcconfig sets a team)
# and packages it into build/Bobnevis.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null && xcodegen generate >/dev/null
xcodebuild -project Bobnevis.xcodeproj -scheme Bobnevis -configuration Release \
  -derivedDataPath build/DD-release clean build | grep -E "error:|BUILD" || true

APP=build/DD-release/Build/Products/Release/Bobnevis.app
[ -d "$APP" ] || { echo "build failed"; exit 1; }

STAGE=build/dmg-stage
rm -rf "$STAGE" build/Bobnevis.dmg
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname Bobnevis -srcfolder "$STAGE" -ov -format UDZO build/Bobnevis.dmg >/dev/null
rm -rf "$STAGE"
echo "Built build/Bobnevis.dmg"
