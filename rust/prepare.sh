#!/bin/sh
# Stage the pinned speech and text assets listed in models.sha256.
set -eu
cd "$(dirname "$0")"
rev=39021c5372df3d311c9968583c60331e03ab097b
models=7a22af6ecb5b28aab96afb92be6b528b079a4d7d
bina=https://huggingface.co/SamModelLab/bina-embed-fa-12m/resolve/2373c431e9842e2ad9bb1dea2337c283f84fa5f2
check_hashes() {
  if command -v sha256sum >/dev/null; then sha256sum -c "$@"; else shasum -a 256 -c "$@"; fi
}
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
  if ! echo "$hash  models/$file" | check_hashes - >/dev/null 2>&1; then
    if [ -f "$cache/$file" ]; then
      cp "$cache/$file" "models/$file.part"
    else
      case "$file" in
        bina-tokenizer.json) url="$bina/tokenizer.json" ;;
        bina-int8.safetensors) url="$bina/model_int8.safetensors" ;;
        *) url="https://huggingface.co/TelegramMessenger/TinyASR/resolve/$models/models/$file" ;;
      esac
      curl -fL --retry 3 "$url" -o "models/$file.part"
    fi
    echo "$hash  models/$file.part" | check_hashes -
    mv "models/$file.part" "models/$file"
  fi
done < models.sha256
(cd models && check_hashes ../models.sha256)
