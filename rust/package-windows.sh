#!/bin/sh
# Run in Git Bash with a Windows Rust toolchain, or pass two cross-built executables.
set -eu
cd "$(dirname "$0")"
./prepare.sh
if [ "$#" = 0 ]; then
    cargo build --locked --release --manifest-path desktop/Cargo.toml
    cargo build --locked --release
    set -- desktop/target/release/bobnevis.exe target/release/bobnevis-core.exe
fi
[ "$#" = 2 ] || { echo "Usage: $0 [desktop.exe cli.exe]" >&2; exit 2; }
dist=${BOBNEVIS_DIST:-dist}
mkdir -p "$dist"
stage=$(mktemp -d "$dist/win.XXXXXX")
trap 'rm -rf "$stage"' EXIT
dir="$stage/Bobnevis"
mkdir -p "$dir/models"
cp "$1" "$dir/Bobnevis.exe"
cp "$2" "$dir/Bobnevis-CLI.exe"
cp models.sha256 Bina-LICENSE.txt windows/README.md vendor/tinyasr/LICENSE ../App/Resources/Fonts/Vazirmatn-OFL.txt ../App/Resources/Fonts/FONTS-LICENSES.md "$dir/"
while read -r hash file; do
    cp "models/$file" "$dir/models/"
done <models.sha256
(cd "$dir/models" && shasum -a 256 -c ../models.sha256)
(cd "$stage" && zip -qr -n .gz portable.zip Bobnevis && unzip -tq portable.zip)
mv "$stage/portable.zip" "$dist/Bobnevis-Windows-x64.zip"
du -h "$dist/Bobnevis-Windows-x64.zip"
