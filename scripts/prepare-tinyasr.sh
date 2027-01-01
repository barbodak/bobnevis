#!/bin/bash
# Build the pinned, dependency-free Rust runtime. Only language packs are downloaded at run time.
set -euo pipefail
cd "$(dirname "$0")/.."
revision=39021c5372df3d311c9968583c60331e03ab097b
out="$PWD/Packages/BobnevisKit/Vendor/CTinyASR.xcframework"
work="$PWD/build/tinyasr/$revision"
stamp="$PWD/build/tinyasr/prepared"
if [[ -f "$out/Info.plist" && -f "$stamp" && "$(cat "$stamp")" == "$revision" ]]; then
    exit 0
fi
export PATH="$PATH:$HOME/.cargo/bin:/opt/homebrew/opt/rustup/bin"
command -v cargo >/dev/null || { echo "Install Rust with rustup before building TinyASR." >&2; exit 1; }
mkdir -p "$work" "$(dirname "$out")"
cd "$work"
if [[ ! -d source/.git ]]; then
    git init -q source
    git -C source remote add origin https://github.com/dkaraush/tinyasr.git
fi
# Skip upstream's large model collection.
git -C source sparse-checkout set include src
git -C source fetch --depth 1 --filter=blob:none origin "$revision"
git -C source checkout --detach "$revision"
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo build --manifest-path source/Cargo.toml --release --features c-api --offline
mkdir -p headers
cp source/include/{tinyasr,tinylid}.h headers/
cat > headers/module.modulemap <<'MODULE'
module CTinyASR {
    header "tinyasr.h"
    header "tinylid.h"
    export *
}
MODULE
cp source/target/release/libtinyasr.a libCTinyASR.a
rm -rf CTinyASR.xcframework
xcodebuild -create-xcframework -library libCTinyASR.a -headers headers -output CTinyASR.xcframework
rm -rf "$out"
mv CTinyASR.xcframework "$out"
echo "$revision" > "$stamp"
