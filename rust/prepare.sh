#!/bin/sh
# Stage immutable inputs. Only the four selected assets enter the app bundle.
set -eu
cd "$(dirname "$0")"
rev=39021c5372df3d311c9968583c60331e03ab097b
models=7a22af6ecb5b28aab96afb92be6b528b079a4d7d
mkdir -p vendor models
if [ ! -f "vendor/tinyasr/.rev" ] || [ "$(cat vendor/tinyasr/.rev)" != "$rev" ]; then
  src="../build/tinyasr/$rev/source"
  if [ ! -d "$src/.git" ] || [ "$(git -C "$src" rev-parse HEAD)" != "$rev" ]; then
    src=vendor/upstream
    git init -q "$src"
    git -C "$src" config remote.origin.url https://github.com/dkaraush/tinyasr.git
    git -C "$src" config remote.origin.promisor true
    git -C "$src" config remote.origin.partialclonefilter blob:none
    git -C "$src" fetch --filter=blob:none --depth=1 origin "$rev"
  fi
  mkdir -p vendor/tinyasr/src
  git -C "$src" archive "$rev:src" > vendor/source.tar
  tar xf vendor/source.tar -C vendor/tinyasr/src
  git -C "$src" show "$rev:Cargo.toml" > vendor/tinyasr/Cargo.toml
  git -C "$src" show "$rev:LICENSE" > vendor/tinyasr/LICENSE
  rm vendor/source.tar
  echo "$rev" > vendor/tinyasr/.rev
fi
cache="${BOBNEVIS_MODEL_CACHE:-$HOME/Library/Application Support/Bobnevis/Models/models/TelegramMessenger/TinyASR/tinyasr}"
while read -r hash file; do
  if ! echo "$hash  models/$file" | shasum -a 256 -c - >/dev/null 2>&1; then
    if [ -f "$cache/$file" ]; then
      cp "$cache/$file" "models/$file.part"
    else
      curl -fL --retry 3 "https://huggingface.co/TelegramMessenger/TinyASR/resolve/$models/models/$file" -o "models/$file.part"
    fi
    echo "$hash  models/$file.part" | shasum -a 256 -c -
    mv "models/$file.part" "models/$file"
  fi
done < models.sha256
(cd models && shasum -a 256 -c ../models.sha256)
