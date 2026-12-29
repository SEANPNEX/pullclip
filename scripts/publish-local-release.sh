#!/usr/bin/env bash
# Publish already-staged local builds in dist/release-v<version>/ directly to GitHub Releases
# without using GitHub Actions. Run from your local terminal where `gh` is authenticated.
set -euo pipefail

VERSION="${1:-2.0.3}"
VERSION="${VERSION#v}"
TAG="v${VERSION}"
REPO="SEANPNEX/pullclip"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE_DIR="$ROOT_DIR/dist/release-${TAG}"
NOTES_FILE="$STAGE_DIR/release-notes-${TAG}.md"
SUMS_FILE="$STAGE_DIR/SHA256SUMS.txt"
MANIFEST_FILE="$STAGE_DIR/release.json"

if [[ -f "$STAGE_DIR/Pullclip-${VERSION}-macOS.dmg" ]]; then
  MAC_ASSET="$STAGE_DIR/Pullclip-${VERSION}-macOS.dmg"
elif [[ -f "$STAGE_DIR/Pullclip-${VERSION}-macOS.zip" ]]; then
  MAC_ASSET="$STAGE_DIR/Pullclip-${VERSION}-macOS.zip"
else
  echo "ERROR: Missing macOS artifact in $STAGE_DIR. Run: bash scripts/local-release.sh ${VERSION}" >&2
  exit 1
fi

APK_ASSET="$STAGE_DIR/PullclipAndroid-${VERSION}-debug.apk"
for req in "$APK_ASSET" "$SUMS_FILE" "$MANIFEST_FILE" "$NOTES_FILE"; do
  if [[ ! -f "$req" ]]; then
    echo "ERROR: Missing required staged file: $req" >&2
    exit 1
  fi
done

echo "==> Verifying local SHA-256 checksums in $STAGE_DIR..."
(cd "$STAGE_DIR" && shasum -a 256 -c SHA256SUMS.txt)

echo "==> Cancelling any queued or in-progress GitHub Actions runs on $REPO..."
for status in in_progress queued; do
  run_ids="$(gh run list --repo "$REPO" --status "$status" --json databaseId -q '.[].databaseId' 2>/dev/null || true)"
  for id in $run_ids; do
    gh run cancel "$id" --repo "$REPO" >/dev/null 2>&1 && echo "Cancelled GitHub Actions run #$id ($status)" || true
  done
done

ASSETS=("$MAC_ASSET" "$APK_ASSET" "$SUMS_FILE" "$MANIFEST_FILE")
if [[ -f "$ROOT_DIR/THIRD_PARTY_LICENSES.txt" ]]; then
  ASSETS+=("$ROOT_DIR/THIRD_PARTY_LICENSES.txt")
fi

echo "==> Publishing local builds directly to GitHub Release ${TAG}..."
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release edit "$TAG" --repo "$REPO" --title "Pullclip ${TAG}" --notes-file "$NOTES_FILE" --latest
  gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO" --clobber
else
  gh release create "$TAG" "${ASSETS[@]}" \
    --repo "$REPO" \
    --title "Pullclip ${TAG}" \
    --notes-file "$NOTES_FILE" \
    --latest
fi

echo "==> Live release: https://github.com/${REPO}/releases/tag/${TAG}"
