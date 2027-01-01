#!/bin/sh
# Package the x86-64 desktop and CLI together. Cross builds may supply both binaries.
set -eu
cd "$(dirname "$0")"
./prepare.sh
if [ "$#" = 0 ]; then
    cargo build --locked --release --manifest-path desktop/Cargo.toml
    cargo build --locked --release --bin bobnevis-core
    set -- desktop/target/release/bobnevis target/release/bobnevis-core
fi
[ "$#" = 2 ] || { echo "Usage: $0 [desktop cli]" >&2; exit 2; }
dist=${BOBNEVIS_DIST:-dist}
mkdir -p "$dist"
stage=$(mktemp -d "$dist/linux.XXXXXXXX")
trap 'rm -r "$stage"' EXIT
runtime=${APPIMAGE_RUNTIME:-$stage/runtime-x86_64}
if [ ! -f "$runtime" ]; then
    curl -fsSL --retry 2 -o "$stage/runtime-x86_64" https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-x86_64
    runtime=$stage/runtime-x86_64
fi
echo "617aa77314d57c8b8e4fae9c3f0b35af7b30d5529cb69e98f64f92510ed98a46  $runtime" | shasum -a 256 -c -
app="$stage/Bobnevis.AppDir"
bin="$app/usr/bin"
doc="$app/usr/share/doc/bobnevis"
mkdir -p "$bin/models" "$doc" "$app/usr/lib" "$app/usr/share/applications" "$app/usr/share/icons/hicolor/256x256/apps"
for exe in "$1" "$2"; do
    file "$exe" | grep -Eq 'ELF 64-bit .*x86-64' || { echo "Expected a Linux x86-64 executable" >&2; exit 1; }
done
install -m 755 "$1" "$bin/bobnevis"
install -m 755 "$2" "$bin/bobnevis-core"
install -m 755 linux/AppRun "$app/AppRun"
cp linux/bobnevis.desktop "$app/usr/share/applications/"
cp desktop/pip/icon-256.png "$app/usr/share/icons/hicolor/256x256/apps/bobnevis.png"
ln -s usr/share/applications/bobnevis.desktop "$app/bobnevis.desktop"
ln -s usr/share/icons/hicolor/256x256/apps/bobnevis.png "$app/bobnevis.png"
ln -s bobnevis.png "$app/.DirIcon"
cp models.sha256 "$bin/"
cp Bina-LICENSE.txt linux/README.md ../App/Resources/Fonts/Vazirmatn-OFL.txt ../App/Resources/Fonts/FONTS-LICENSES.md "$doc/"
cp vendor/tinyasr/LICENSE "$doc/TinyASR-LICENSE"
for pkg in libxkbcommon0 libxkbcommon-x11-0 libxcb-xkb1; do
    cp -L "${SYSROOT:-}/usr/share/doc/$pkg/copyright" "$doc/$pkg-copyright"
done
for lib in libxkbcommon.so.0 libxkbcommon-x11.so.0 libxcb-xkb.so.1; do
    cp -L "${SYSROOT:-}/usr/lib/x86_64-linux-gnu/$lib" "$app/usr/lib/"
done
while read -r hash file; do
    cp "models/$file" "$bin/models/"
done <models.sha256
(cd "$bin/models" && shasum -a 256 -c ../models.sha256)
mksquashfs "$app" "$stage/image.squashfs" -noappend -comp gzip -b 131072 -all-root -no-xattrs -no-progress -processors 3
cat "$runtime" "$stage/image.squashfs" >"$stage/Bobnevis-x86_64.AppImage"
chmod 755 "$stage/Bobnevis-x86_64.AppImage"
mv "$stage/Bobnevis-x86_64.AppImage" "$dist/"
du -h "$dist/Bobnevis-x86_64.AppImage"
