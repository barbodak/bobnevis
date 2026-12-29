#!/bin/sh
# Use the studio's two transparent Save PNG exports, Full figure then Close-up.
# Run from any directory. Only updating the artwork requires ImageMagick.
set -eu
dest="$(dirname "$0")/pip"
mkdir -p "$dest"
magick "${1:?Full figure PNG required}" -trim +repage -resize 364x364 -gravity center \
    -background none -extent 384x384 -strip -depth 8 "PNG32:$dest/full.png"
magick -size 872x872 'gradient:#fff6e8-#ffc592' \
    \( "${2:?Close-up PNG required}" -resize 924x924 \) -gravity south -compose over -composite \
    \( -size 872x872 xc:none -fill white -draw 'roundrectangle 0,0 871,871 206,206' \) \
    -alpha on -compose dstin -composite -compose over -background none -gravity center -extent 1024x1024 \
    -strip -depth 8 "PNG32:$dest/icon-1024.png"
for size in 16 32 64 128 256 512; do
    magick "$dest/icon-1024.png" -resize "${size}x${size}" -strip -depth 8 "PNG32:$dest/icon-$size.png"
done
