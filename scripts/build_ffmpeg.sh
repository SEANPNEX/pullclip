#!/bin/sh
# Build a minimal static ffmpeg containing only what Pullclip uses (~3-6 MB instead of 80-130 MB).
#
#   scripts/build_ffmpeg.sh macos     # on a Mac (native arch)      -> src/pullclip/bin/ffmpeg
#   scripts/build_ffmpeg.sh linux     # on Linux                    -> src/pullclip/bin/ffmpeg
#   scripts/build_ffmpeg.sh windows   # on Linux/WSL with mingw-w64 -> src/pullclip/bin/ffmpeg.exe
#   scripts/build_ffmpeg.sh android   # needs ANDROID_NDK_HOME      -> vendor/android/jniLibs/arm64-v8a/libffmpeg.so
#
# Features: decode H.264/HEVC/VP8/VP9/AAC/MP3/Opus/Vorbis; encode GIF + AAC; MP4/M4A/WebM/MKV/GIF;
# filters for GIF palettes and scaling. No external libraries, so the result has no dependencies.
set -eu

TARGET=${1:?usage: build_ffmpeg.sh macos|linux|windows|android}
VERSION=${FFMPEG_VERSION:-8.1.3}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
WORK=${FFMPEG_WORK:-$ROOT/build/ffmpeg}
JOBS=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)

mkdir -p "$WORK"
cd "$WORK"
if [ ! -d "ffmpeg-$VERSION" ]; then
  echo "Downloading ffmpeg $VERSION..."
  if curl -fsSL --retry 4 --retry-all-errors -o "ffmpeg-$VERSION.tar.xz" "https://ffmpeg.org/releases/ffmpeg-$VERSION.tar.xz"; then
    tar xf "ffmpeg-$VERSION.tar.xz"
  else  # official GitHub mirror of the same release tag
    curl -fsSL --retry 4 --retry-all-errors -o "ffmpeg-$VERSION.tar.gz" "https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n$VERSION.tar.gz"
    tar xzf "ffmpeg-$VERSION.tar.gz" && mv "FFmpeg-n$VERSION" "ffmpeg-$VERSION"
  fi
fi
SRC="$WORK/ffmpeg-$VERSION"
OUT="$WORK/out-$TARGET"
rm -rf "$OUT" && mkdir -p "$OUT"
cd "$OUT"

COMMON="
  --disable-everything --disable-autodetect --disable-doc --disable-debug --disable-network
  --disable-ffplay --disable-ffprobe --disable-avdevice --enable-small
  --enable-static --disable-shared
  --enable-swscale --enable-swresample
  --enable-protocol=file,pipe
  --enable-demuxer=mov,matroska,mpegts,aac,mp3,ogg,wav,flv,h264,hevc
  --enable-muxer=mp4,mov,ipod,matroska,webm,gif,adts,ogg,opus,null
  --enable-decoder=h264,hevc,vp8,vp9,aac,aac_latm,mp3,mp3float,opus,vorbis,flac,pcm_s16le
  --enable-encoder=gif,aac
  --enable-parser=h264,hevc,aac,aac_latm,mpegaudio,vp8,vp9,opus,vorbis
  --enable-bsf=aac_adtstoasc,h264_mp4toannexb,hevc_mp4toannexb,extract_extradata,vp9_superframe,null
  --enable-filter=buffer,buffersink,abuffer,abuffersink,fps,scale,split,palettegen,paletteuse,format,aformat,null,anull,aresample,setpts,trim,atrim,copy
"
asm_flag() { command -v nasm >/dev/null 2>&1 || echo "--disable-x86asm"; }

case "$TARGET" in
  macos)
    # shellcheck disable=SC2086
    "$SRC/configure" $COMMON $(asm_flag) --cc=clang \
      --extra-cflags="-mmacosx-version-min=12.0" --extra-ldflags="-mmacosx-version-min=12.0"
    BIN=ffmpeg DEST="$ROOT/src/pullclip/bin/ffmpeg" ;;
  linux)
    # shellcheck disable=SC2086
    "$SRC/configure" $COMMON $(asm_flag) --extra-ldflags="-static"
    BIN=ffmpeg DEST="$ROOT/src/pullclip/bin/ffmpeg" ;;
  windows)
    # shellcheck disable=SC2086
    "$SRC/configure" $COMMON $(asm_flag) --enable-cross-compile --target-os=mingw32 --arch=x86_64 \
      --cross-prefix=x86_64-w64-mingw32- --extra-ldflags="-static"
    BIN=ffmpeg.exe DEST="$ROOT/src/pullclip/bin/ffmpeg.exe" ;;
  android)
    NDK=${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME to an Android NDK (r26+)}
    TC=$(echo "$NDK"/toolchains/llvm/prebuilt/*)
    API=29
    # shellcheck disable=SC2086
    "$SRC/configure" $COMMON --enable-cross-compile --target-os=android --arch=aarch64 --enable-pic \
      --cc="$TC/bin/aarch64-linux-android$API-clang" --cxx="$TC/bin/aarch64-linux-android$API-clang++" \
      --nm="$TC/bin/llvm-nm" --ar="$TC/bin/llvm-ar" --ranlib="$TC/bin/llvm-ranlib" --strip="$TC/bin/llvm-strip"
    # Android only lets apps execute files from their native-lib dir, and only names like lib*.so.
    BIN=ffmpeg DEST="$ROOT/vendor/android/jniLibs/arm64-v8a/libffmpeg.so" ;;
  *)
    echo "unknown target: $TARGET" >&2; exit 1 ;;
esac

make -j"$JOBS" >/dev/null
mkdir -p "$(dirname "$DEST")"
cp "$BIN" "$DEST"
chmod +x "$DEST"
echo "Built $DEST ($(du -h "$DEST" | cut -f1))"
