#!/bin/sh
# Regenerate app icons from icons/pullclip.svg (needs rsvg-convert + ImageMagick; iconutil on macOS).
set -e
cd "$(dirname "$0")/../icons"
for s in 16 32 48 64 72 96 128 144 180 192 256 512 1024; do
  rsvg-convert -w $s -h $s pullclip.svg -o pullclip-$s.png
done
# Android launcher icons: Briefcase wants square + round variants.
for s in 48 72 96 144 192; do
  cp pullclip-$s.png pullclip-square-$s.png
  magick pullclip-$s.png \( -size ${s}x${s} xc:none -fill white -draw "circle $((s/2)),$((s/2)) $((s/2)),0" \) \
    -compose DstIn -composite pullclip-round-$s.png
done
magick pullclip-16.png pullclip-32.png pullclip-48.png pullclip-64.png pullclip-128.png pullclip-256.png pullclip.ico
if command -v iconutil >/dev/null; then
  rm -rf pullclip.iconset && mkdir pullclip.iconset
  for s in 16 32 128 256 512; do
    cp pullclip-$s.png pullclip.iconset/icon_${s}x${s}.png
    cp pullclip-$((s * 2)).png pullclip.iconset/icon_${s}x${s}@2x.png
  done
  iconutil -c icns pullclip.iconset -o pullclip.icns && rm -rf pullclip.iconset
fi
rm -f pullclip-16.png pullclip-32.png pullclip-64.png pullclip-128.png pullclip-1024.png
echo "icons ready"
