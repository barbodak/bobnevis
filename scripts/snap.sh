#!/bin/bash
# Dev helper: build (Debug) and save window snapshots for UI review.
#   scripts/snap.sh [name] [ENV=VAL ...]
set -e
cd "$(dirname "$0")/.."
NAME=${1:-main}; shift || true
xcodebuild -project Bobnevis.xcodeproj -scheme Bobnevis -configuration Debug -derivedDataPath build/DD build 2>&1 | grep -E "^/.*error:" | sort -u || true
pkill -x Bobnevis 2>/dev/null || true
env BOBNEVIS_SNAPSHOT="$PWD/build/shot-$NAME.png" "$@" build/DD/Build/Products/Debug/Bobnevis.app/Contents/MacOS/Bobnevis >/dev/null 2>&1 || true
echo "build/shot-$NAME.png"
