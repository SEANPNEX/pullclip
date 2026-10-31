#!/bin/sh
# Build Pullclip.app and a .dmg for this Mac's architecture.  Output: dist/Pullclip-<version>.dmg
#   scripts/build_macos.sh            # ad-hoc signed (runs on this Mac; others must right-click → Open)
#   SIGN_ID="Developer ID Application: Name (TEAMID)" scripts/build_macos.sh   # signed + notarizable
set -eu
cd "$(dirname "$0")/.."
. scripts/_briefcase_env.sh

[ -f src/pullclip/bin/ffmpeg ] || scripts/build_ffmpeg.sh macos
[ -f icons/pullclip.icns ] || scripts/make_icons.sh

"$BRIEFCASE" build macOS app --update --update-requirements --no-input
if [ -n "${SIGN_ID:-}" ]; then
  "$BRIEFCASE" package macOS app --identity "$SIGN_ID" --no-input
else
  "$BRIEFCASE" package macOS app --adhoc-sign --no-input
fi
ls -lh dist/*.dmg
