#!/bin/sh
set -eu
cd "$(dirname "$0")"
mode=${1:-release}
case "$mode" in
  release) name="Bobnevis";;
  debug) name="Bobnevis Preview";;
  *) exit 2;;
esac
export MACOSX_DEPLOYMENT_TARGET=14.0
# A consistent Apple signing identity lets macOS recognize subsequent builds.
identity=${BOBNEVIS_SIGN_IDENTITY:--}
./prepare.sh
if [ "${SKIP_BUILD:-0}" != 1 ]; then
  (cd desktop && cargo build --locked --profile "$(if [ "$mode" = debug ]; then echo dev; else echo release; fi)")
fi
app="${BOBNEVIS_DIST:-dist}/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/models"
swift build --package-path speakers -c release -j 2 --disable-automatic-resolution
cp speakers/.build/release/Voices "$app/Contents/MacOS/"
codesign --force --sign "$identity" "$app/Contents/MacOS/Voices"
install -m 644 speakers/.build/checkouts/WhisperKit/LICENSE "$app/Contents/Resources/SpeakerKit-LICENSE"
cargo build --release --locked --bin bobnevis-core
cp target/release/bobnevis-core "$app/Contents/MacOS/bobnevis-cli"
codesign --force --sign "$identity" "$app/Contents/MacOS/bobnevis-cli"
cp ../App/Resources/Fonts/FONTS-LICENSES.md "$app/Contents/Resources/"
cp desktop/Info.plist "$app/Contents/"
if [ "$mode" = debug ]; then
    /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.bobnevis.rust.dev' "$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName $name" "$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $name" "$app/Contents/Info.plist"
fi
cp "desktop/target/$mode/bobnevis" "$app/Contents/MacOS/"
while read -r hash file; do
    cp "models/$file" "$app/Contents/Resources/models/"
done < models.sha256
cp ../App/Resources/Fonts/Vazirmatn-OFL.txt "$app/Contents/Resources/"
cp models.sha256 Bina-LICENSE.txt vendor/tinyasr/LICENSE "$app/Contents/Resources/"
icons="$app/Contents/Resources/AppIcon.iconset"
mkdir -p "$icons"
for s in 16 32 128 256 512; do
    cp "desktop/pip/icon-$s.png" "$icons/icon_${s}x${s}.png"
    cp "desktop/pip/icon-$((s*2)).png" "$icons/icon_${s}x${s}@2x.png"
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
rm -r "$icons"
cp desktop/pip/icon-64.png "$app/Contents/Resources/Pip.png"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
du -sh "$app"
