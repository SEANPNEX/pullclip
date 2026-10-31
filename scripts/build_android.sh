#!/bin/sh
# Build an installable Android APK (arm64).  Output: dist/Pullclip-<version>.apk  (debug-signed, for sideloading)
#   scripts/build_android.sh           # debug-signed APK you can install directly
#   scripts/build_android.sh aab       # Play Store bundle (sign it with your upload key afterwards)
# Briefcase downloads its own JDK + Android SDK on first run and asks you to accept Google's SDK licenses.
set -eu
cd "$(dirname "$0")/.."
. scripts/_briefcase_env.sh
FORMAT=${1:-debug-apk}
NDK_VERSION=${NDK_VERSION:-27.3.13750724}

if [ ! -f vendor/android/jniLibs/arm64-v8a/libffmpeg.so ]; then
  if [ -z "${ANDROID_NDK_HOME:-}" ]; then
    # Use the SDK Briefcase manages (or ANDROID_HOME) and install the NDK into it.
    SDK=${ANDROID_HOME:-}
    if [ -z "$SDK" ]; then
      case "$(uname -s)" in
        Darwin) SDK="$HOME/Library/Caches/org.beeware.briefcase/tools/android_sdk" ;;
        *)      SDK="$HOME/.cache/briefcase/tools/android_sdk" ;;
      esac
    fi
    [ -d "$SDK" ] || "$BRIEFCASE" create android --no-input  # bootstraps JDK + SDK
    if [ ! -d "$SDK/ndk/$NDK_VERSION" ]; then
      JAVA_HOME=${JAVA_HOME:-$(dirname "$SDK")/java17}
      [ -d "$JAVA_HOME/Contents/Home" ] && JAVA_HOME="$JAVA_HOME/Contents/Home"
      # Briefcase installs cmdline-tools under a version folder (e.g. 19.0) rather than "latest".
      SDKMANAGER=$(ls -d "$SDK"/cmdline-tools/*/bin/sdkmanager | sort -V | tail -1)
      JAVA_HOME="$JAVA_HOME" "$SDKMANAGER" --install "ndk;$NDK_VERSION"
    fi
    ANDROID_NDK_HOME="$SDK/ndk/$NDK_VERSION"
  fi
  ANDROID_NDK_HOME="$ANDROID_NDK_HOME" scripts/build_ffmpeg.sh android
fi
[ -f icons/pullclip-round-192.png ] || scripts/make_icons.sh

"$BRIEFCASE" build android --update --update-requirements --no-input
"$BRIEFCASE" package android -p "$FORMAT" --no-input
ls -lh dist/*.apk dist/*.aab 2>/dev/null || true
