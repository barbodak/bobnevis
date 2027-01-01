#!/bin/bash
# Package the Rust desktop app by default. Keep legacy builds separate.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
case "${1:-}" in
  "")
    rust/package-macos.sh release
    APP=rust/dist/Bobnevis.app
    NAME=Bobnevis
    ;;
  --deprecated-swift)
    NAME="Bobnevis (Deprecated Swift)"
    scripts/prepare-tinyasr.sh
    command -v xcodegen >/dev/null && xcodegen generate >/dev/null
    xcodebuild -project Bobnevis.xcodeproj -scheme Bobnevis -configuration Release \
      -derivedDataPath build/DD-release ARCHS=arm64 clean build

    APP=build/DD-release/Build/Products/Release/Bobnevis.app
    [ -d "$APP" ] || { echo "build failed"; exit 1; }
    ;;
  *) echo "Usage: $0 [--deprecated-swift]" >&2; exit 2 ;;
esac
STAGE=$(mktemp -d build/dmg-stage.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/$NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO "build/$NAME.dmg" >/dev/null
echo "Built build/$NAME.dmg"
