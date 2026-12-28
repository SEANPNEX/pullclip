#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

RUN_WINDOWS=0
RUN_ANDROID=0
RUN_APPLE=0

if [ "$#" -eq 0 ]; then
  RUN_WINDOWS=1
  RUN_ANDROID=1
  RUN_APPLE=1
else
  for arg in "$@"; do
    case "$arg" in
      --windows) RUN_WINDOWS=1 ;;
      --android) RUN_ANDROID=1 ;;
      --apple)   RUN_APPLE=1 ;;
      --all)     RUN_WINDOWS=1; RUN_ANDROID=1; RUN_APPLE=1 ;;
      -h|--help)
        echo "Usage: $0 [--windows] [--android] [--apple] [--all]"
        exit 0
        ;;
      *)
        echo "Unknown option: $arg" >&2
        exit 1
        ;;
    esac
  done
fi

banner() {
  printf '\n====================================================================\n'
  printf '  %s\n' "$1"
  printf '====================================================================\n'
}

if [ "$RUN_WINDOWS" -eq 1 ]; then
  banner "1. PullclipWindows (.NET 8 xUnit tests)"
  if ! command -v dotnet >/dev/null 2>&1; then
    echo "ERROR: dotnet SDK not found on PATH." >&2
    exit 1
  fi
  (
    cd "$ROOT_DIR/PullclipWindows"
    dotnet test PullclipWindows.Tests/PullclipWindows.Tests.csproj -c Release
  )
fi

if [ "$RUN_ANDROID" -eq 1 ]; then
  banner "2. PullclipAndroid (Kotlin/Compose JUnit tests + Debug APK)"
  if [ -z "${JAVA_HOME:-}" ]; then
    if [ -d "/opt/homebrew/opt/openjdk@17" ]; then
      export JAVA_HOME="/opt/homebrew/opt/openjdk@17"
    elif [ -d "/usr/local/opt/openjdk@17" ]; then
      export JAVA_HOME="/usr/local/opt/openjdk@17"
    fi
  fi
  if [ -z "${ANDROID_HOME:-}" ] && [ -d "$HOME/Library/Android/sdk" ]; then
    export ANDROID_HOME="$HOME/Library/Android/sdk"
  fi
  (
    cd "$ROOT_DIR/PullclipAndroid"
    sh ./gradlew testDebugUnitTest assembleDebug
  )
fi

if [ "$RUN_APPLE" -eq 1 ]; then
  banner "3. Pullclip Apple (macOS SwiftUI Release build + XCTest)"
  if [ "$(uname -s)" != "Darwin" ]; then
    echo "Skipping Apple build on non-macOS host."
  else
    (
      cd "$ROOT_DIR/Pullclip"
      xcodebuild test \
        -project Pullclip.xcodeproj \
        -scheme Pullclip \
        -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath build/DerivedData \
        CODE_SIGNING_ALLOWED=NO
      xcodebuild build \
        -project Pullclip.xcodeproj \
        -scheme Pullclip \
        -configuration Release \
        -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath build/DerivedData \
        CODE_SIGNING_ALLOWED=NO
    )
  fi
fi

banner "ALL SELECTED PULLCLIP LOCAL CI CHECKS PASSED"
