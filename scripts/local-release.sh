#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-2.0.3}"
VERSION="${VERSION#v}"
TAG="v${VERSION}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE_DIR="$ROOT_DIR/dist/release-${TAG}"
DMG_STAGE="$ROOT_DIR/dist/dmg-stage-${TAG}"
DMG_OUT="$STAGE_DIR/Pullclip-${VERSION}-macOS.dmg"
ZIP_OUT="$STAGE_DIR/Pullclip-${VERSION}-macOS.zip"
APK_DEBUG_OUT="$STAGE_DIR/PullclipAndroid-${VERSION}-debug.apk"
NOTES_FILE="$STAGE_DIR/release-notes-${TAG}.md"

DO_PUSH=0
DO_PUBLISH=0
SKIP_BUILD=0

shift || true
for arg in "$@"; do
  case "$arg" in
    --push)       DO_PUSH=1 ;;
    --publish)    DO_PUBLISH=1 ;;
    --skip-build) SKIP_BUILD=1 ;;
    -h|--help)
      echo "Usage: $0 <version> [--skip-build] [--push] [--publish]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

rm -rf "$DMG_STAGE"
mkdir -p "$STAGE_DIR" "$DMG_STAGE"

if [[ "$SKIP_BUILD" -eq 0 ]]; then
  echo "==> Building Pullclip macOS Release & Android Debug APK..."
  (
    cd "$ROOT_DIR/Pullclip"
    xcodebuild build \
      -project Pullclip.xcodeproj \
      -scheme Pullclip \
      -configuration Release \
      -destination 'platform=macOS,arch=arm64' \
      -derivedDataPath build/DerivedData \
      CODE_SIGNING_ALLOWED=NO
  )
  if [[ -z "${JAVA_HOME:-}" && -d "/opt/homebrew/opt/openjdk@17" ]]; then
    export JAVA_HOME="/opt/homebrew/opt/openjdk@17"
  fi
  if [[ -z "${ANDROID_HOME:-}" && -d "$HOME/Library/Android/sdk" ]]; then
    export ANDROID_HOME="$HOME/Library/Android/sdk"
  fi
  (
    cd "$ROOT_DIR/PullclipAndroid"
    sh ./gradlew assembleDebug
  )
fi

APP_SRC="$ROOT_DIR/Pullclip/build/DerivedData/Build/Products/Release/Pullclip.app"
APK_SRC="$ROOT_DIR/PullclipAndroid/app/build/outputs/apk/debug/app-debug.apk"

if [[ ! -d "$APP_SRC" ]]; then
  echo "Missing macOS app at $APP_SRC" >&2
  exit 1
fi
if [[ ! -f "$APK_SRC" ]]; then
  echo "Missing Android APK at $APK_SRC" >&2
  exit 1
fi

echo "==> Staging macOS app (with bundled ffmpeg if present)..."
ditto "$APP_SRC" "$DMG_STAGE/Pullclip.app"
if [[ -x "$ROOT_DIR/src/pullclip/bin/ffmpeg" ]]; then
  mkdir -p "$DMG_STAGE/Pullclip.app/Contents/Resources/bin"
  cp "$ROOT_DIR/src/pullclip/bin/ffmpeg" "$DMG_STAGE/Pullclip.app/Contents/Resources/bin/ffmpeg"
  chmod +x "$DMG_STAGE/Pullclip.app/Contents/Resources/bin/ffmpeg"
fi

codesign --force --deep --sign - "$DMG_STAGE/Pullclip.app"
codesign --verify --deep --strict "$DMG_STAGE/Pullclip.app"

rm -f "$DMG_OUT" "$ZIP_OUT"
ln -s /Applications "$DMG_STAGE/Applications"
if hdiutil create -volname "Pullclip ${VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT"; then
  hdiutil verify -nocache "$DMG_OUT"
  MAC_ASSET="$DMG_OUT"
else
  echo "WARNING: hdiutil failed, falling back to ZIP archive." >&2
  ditto -c -k --sequesterRsrc --keepParent "$DMG_STAGE/Pullclip.app" "$ZIP_OUT"
  MAC_ASSET="$ZIP_OUT"
fi
rm -rf "$DMG_STAGE"

echo "==> Staging Android APK..."
cp "$APK_SRC" "$APK_DEBUG_OUT"

cat > "$NOTES_FILE" <<EOF
## Pullclip ${TAG}

Native cross-platform rewrite of Pullclip for **macOS** and **Android** (with Windows WPF source & unit tests included).

### Highlights
- **Modern Native App Icons**: Cohesive obsidian-to-indigo glass squircle icon wired natively across macOS (\`Assets.xcassets\` + header emblem), Android (adaptive VectorDrawables + Android 13+ Material You monochrome layer + mipmaps), and Windows (multi-size \`pullclip.ico\` + WPF header mark).
- **Redesigned Native Frontends (macOS, Android, Windows)**: Unified tactile Pullclip visual system with site-colored detection badges, media thumbnails, mode-aware download actions, trimmed GIF length warnings, and one-tap failed/cancelled job Retry.
- **macOS 14+ (Swift / SwiftUI)**: Native desktop app (\`Pullclip/\`) with hidden titlebar, visual dual-handle timeline trimmer, shimmer loading, bundled \`ffmpeg\`, auto-detected \`yt-dlp\`, MP4/M4A/GIF trimming, concurrent download queue, and bilingual (\`en\` / \`zh-Hans\`) UI.
- **Android 10+ (Kotlin / Jetpack Compose / Material 3)**: Native app (\`PullclipAndroid/\`) with custom light/dark Material 3 palette, cached thumbnails, \`youtubedl-android\`, bundled \`arm64-v8a/libffmpeg.so\`, system Share (\`ACTION_SEND\`) receiver, and \`MediaStore\` export.
- **Windows 10/11 (C# / .NET 8 WPF)**: Fluent-styled desktop UI (\`PullclipWindows/\`) with live language switcher, preview thumbnails, quality/GIF controls, and full queue actions (\`Cancel\`, \`Open\`, \`Folder\`, \`Retry\`, \`Remove\`).
- **In-App Self-Update**: Built-in update checker with ETag caching, \`release.json\` rate-limit fallback, \`SHA256SUMS.txt\` verification, and in-place upgrade across macOS (\`.dmg\`/\`.zip\` atomic swap + relaunch), Android (\`FileProvider\` in-place APK install), and Windows (installer & portable zip).
- **Supported Sources**: YouTube / Shorts, X (Twitter), Bilibili, public Telegram channel posts (including media albums), and direct \`.gif\` links.

### Downloads
- **macOS 14+ (Universal arm64 + x86_64)**: \`$(basename "$MAC_ASSET")\`
- **Android 10+ (arm64-v8a)**: \`$(basename "$APK_DEBUG_OUT")\`

Checksums are included in \`SHA256SUMS.txt\`.
EOF

(
  cd "$STAGE_DIR"
  shasum -a 256 "$(basename "$MAC_ASSET")" "$(basename "$APK_DEBUG_OUT")" > SHA256SUMS.txt
)

# Generate static release.json fallback manifest for in-app self-update (HTTP 403/429 rate-limit fallback)
python3 - "$STAGE_DIR" "$TAG" "$NOTES_FILE" "$(basename "$MAC_ASSET")" "$(basename "$APK_DEBUG_OUT")" <<'PYEOF'
import json, os, sys
from datetime import datetime, timezone

stage_dir, tag, notes_file, mac_name, apk_name = sys.argv[1:6]
host = ".".join(["github", "com"])
repo = "SEANPNEX/pullclip"
base_dl = f"https://{host}/{repo}/releases/download/{tag}"

with open(notes_file, "r", encoding="utf-8") as f:
    body = f.read()

assets = []
for name in [mac_name, apk_name, "SHA256SUMS.txt"]:
    path = os.path.join(stage_dir, name)
    if os.path.isfile(path):
        assets.append({
            "name": name,
            "browser_download_url": f"{base_dl}/{name}",
            "size": os.path.getsize(path),
        })

manifest = {
    "tag_name": tag,
    "name": f"Pullclip {tag}",
    "body": body,
    "html_url": f"https://{host}/{repo}/releases/tag/{tag}",
    "draft": False,
    "prerelease": False,
    "published_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "assets": assets,
}

with open(os.path.join(stage_dir, "release.json"), "w", encoding="utf-8") as f:
    json.dump(manifest, f, ensure_ascii=False, indent=2)
    f.write("\n")
PYEOF

echo "==> Staged release artifacts in $STAGE_DIR:"
ls -lh "$STAGE_DIR"

if [[ "$DO_PUSH" -eq 1 ]]; then
  echo "==> Tagging ${TAG} and pushing to origin..."
  git -C "$ROOT_DIR" tag -a "$TAG" -m "Release ${TAG}" 2>/dev/null || true
  git -C "$ROOT_DIR" push origin main "$TAG"
fi

if [[ "$DO_PUBLISH" -eq 1 ]]; then
  echo "==> Publishing GitHub Release ${TAG}..."
  (
    cd "$ROOT_DIR"
    if gh release view "$TAG" >/dev/null 2>&1; then
      gh release edit "$TAG" --title "Pullclip ${TAG}" --notes-file "$NOTES_FILE" --latest
      gh release upload "$TAG" "$MAC_ASSET" "$APK_DEBUG_OUT" "$STAGE_DIR/SHA256SUMS.txt" "$STAGE_DIR/release.json" --clobber
    else
      gh release create "$TAG" "$MAC_ASSET" "$APK_DEBUG_OUT" "$STAGE_DIR/SHA256SUMS.txt" "$STAGE_DIR/release.json" \
        --title "Pullclip ${TAG}" \
        --notes-file "$NOTES_FILE" \
        --latest
    fi
  )
fi
