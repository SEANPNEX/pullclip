#!/usr/bin/env bash
# Regenerate all Pullclip icons from icons/pullclip.svg and icons/pullclip-fullbleed.svg.
# Requires rsvg-convert + ImageMagick (magick); iconutil on macOS.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ICON_DIR="$ROOT_DIR/icons"
MAC_APPICON_DIR="$ROOT_DIR/Pullclip/Pullclip/Assets.xcassets/AppIcon.appiconset"
MAC_MARK_DIR="$ROOT_DIR/Pullclip/Pullclip/Assets.xcassets/AppMark.imageset"
ANDROID_RES_DIR="$ROOT_DIR/PullclipAndroid/app/src/main/res"
WIN_ASSETS_DIR="$ROOT_DIR/PullclipWindows/PullclipWindows/Assets"

TMP_DIR="$(mktemp -d /tmp/pullclip-icons.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 1. Render master macOS HIG squircle PNGs from icons/pullclip.svg
for s in 16 32 48 64 72 96 128 144 180 192 256 512 1024; do
  rsvg-convert -w "$s" -h "$s" "$ICON_DIR/pullclip.svg" -o "$TMP_DIR/mac-$s.png"
done

for s in 48 72 96 144 180 192 256 512; do
  cp "$TMP_DIR/mac-$s.png" "$ICON_DIR/pullclip-$s.png"
done

# 2. Populate macOS Xcode Assets.xcassets/AppIcon.appiconset
mkdir -p "$MAC_APPICON_DIR" "$MAC_MARK_DIR"
cp "$TMP_DIR/mac-16.png"   "$MAC_APPICON_DIR/icon_16x16.png"
cp "$TMP_DIR/mac-32.png"   "$MAC_APPICON_DIR/icon_16x16@2x.png"
cp "$TMP_DIR/mac-32.png"   "$MAC_APPICON_DIR/icon_32x32.png"
cp "$TMP_DIR/mac-64.png"   "$MAC_APPICON_DIR/icon_32x32@2x.png"
cp "$TMP_DIR/mac-128.png"  "$MAC_APPICON_DIR/icon_128x128.png"
cp "$TMP_DIR/mac-256.png"  "$MAC_APPICON_DIR/icon_128x128@2x.png"
cp "$TMP_DIR/mac-256.png"  "$MAC_APPICON_DIR/icon_256x256.png"
cp "$TMP_DIR/mac-512.png"  "$MAC_APPICON_DIR/icon_256x256@2x.png"
cp "$TMP_DIR/mac-512.png"  "$MAC_APPICON_DIR/icon_512x512.png"
cp "$TMP_DIR/mac-1024.png" "$MAC_APPICON_DIR/icon_512x512@2x.png"

# Build icons/pullclip.icns via iconutil (macOS)
if command -v iconutil >/dev/null 2>&1; then
  ICONSET="$TMP_DIR/pullclip.iconset"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    cp "$TMP_DIR/mac-$s.png" "$ICONSET/icon_${s}x${s}.png"
    cp "$TMP_DIR/mac-$((s * 2)).png" "$ICONSET/icon_${s}x${s}@2x.png"
  done
  iconutil -c icns "$ICONSET" -o "$ICON_DIR/pullclip.icns"
fi

# 3. Render full-bleed rounded-square master (for Windows .ico, in-app marks, Android legacy)
rsvg-convert -w 1024 -h 1024 "$ICON_DIR/pullclip-fullbleed.svg" -o "$TMP_DIR/full-1024.png"

# Edge-to-edge rounded-square mark (no outer padding) for in-app header emblems
magick "$TMP_DIR/full-1024.png" -alpha set \
  \( -size 1024x1024 xc:none -fill white -draw "roundrectangle 0,0 1023,1023 224,224" \) \
  -compose DstIn -composite -compose Over \
  "$TMP_DIR/mark-1024.png"

# Rounded-square full-weight icon (4% inset = 944x944 inside 1024x1024) for Windows .ico & Android legacy
magick "$TMP_DIR/mark-1024.png" \
  -resize 944x944 -background none -gravity center -extent 1024x1024 \
  "$TMP_DIR/win-1024.png"

# macOS in-app header AppMark (1x/2x/3x for 34pt)
magick "$TMP_DIR/mark-1024.png" -resize 34x34   "$MAC_MARK_DIR/appmark_1x.png"
magick "$TMP_DIR/mark-1024.png" -resize 68x68   "$MAC_MARK_DIR/appmark_2x.png"
magick "$TMP_DIR/mark-1024.png" -resize 102x102 "$MAC_MARK_DIR/appmark_3x.png"

# Windows multi-size .ico + in-app header mark
mkdir -p "$WIN_ASSETS_DIR"
for s in 16 24 32 48 64 128 256; do
  magick "$TMP_DIR/win-1024.png" -resize "${s}x${s}" "$TMP_DIR/win-$s.png"
done
magick "$TMP_DIR/win-16.png" "$TMP_DIR/win-24.png" "$TMP_DIR/win-32.png" \
       "$TMP_DIR/win-48.png" "$TMP_DIR/win-64.png" "$TMP_DIR/win-128.png" \
       "$TMP_DIR/win-256.png" "$ICON_DIR/pullclip.ico"
cp "$ICON_DIR/pullclip.ico" "$WIN_ASSETS_DIR/pullclip.ico"
magick "$TMP_DIR/mark-1024.png" -resize 128x128 "$WIN_ASSETS_DIR/pullclip-mark.png"

# 4. Android legacy launcher mipmaps + icons/ legacy square/round variants
declare -a ANDROID_DENSITIES=("mdpi:48" "hdpi:72" "xhdpi:96" "xxhdpi:144" "xxxhdpi:192")
for entry in "${ANDROID_DENSITIES[@]}"; do
  dpi="${entry%%:*}"
  s="${entry##*:}"
  out_dir="$ANDROID_RES_DIR/mipmap-$dpi"
  mkdir -p "$out_dir"

  # Rounded-square launcher icon
  magick "$TMP_DIR/win-1024.png" -resize "${s}x${s}" "$out_dir/ic_launcher.png"
  cp "$out_dir/ic_launcher.png" "$ICON_DIR/pullclip-square-$s.png"

  # Circle-masked round launcher icon
  magick "$TMP_DIR/full-1024.png" -resize "${s}x${s}" -alpha set \
    \( -size "${s}x${s}" xc:none -fill white -draw "circle $((s / 2)),$((s / 2)) $((s / 2)),1" \) \
    -compose DstIn -composite -compose Over \
    "$out_dir/ic_launcher_round.png"
  cp "$out_dir/ic_launcher_round.png" "$ICON_DIR/pullclip-round-$s.png"
done

echo "All Pullclip icons regenerated cleanly."
