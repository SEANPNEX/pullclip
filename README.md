# Pullclip

Native cross-platform media downloader for **macOS**, **Windows**, and **Android**.

Supports YouTube / Shorts, X (Twitter), Bilibili, public Telegram channel posts, and direct `.gif` links — exporting MP4 video (with quality selection), M4A audio, or trimmed animated GIFs (custom resolution, FPS, and clip range) with bilingual (`English` / `简体中文`) UI.

## Native Clients

| Platform | Directory | Stack | Build / Test |
|---|---|---|---|
| **macOS 14+** | `Pullclip/` | Swift, SwiftUI (`@Observable`), Xcode project | `bash scripts/local-ci.sh --apple` |
| **Windows 10/11** | `PullclipWindows/` | C# / .NET 8 WPF | `bash scripts/local-ci.sh --windows` |
| **Android 10+ (API 29–35)** | `PullclipAndroid/` | Kotlin, Jetpack Compose, Material 3, `youtubedl-android`, `MediaStore` | `bash scripts/local-ci.sh --android` |

### Run Full Local CI

```bash
bash scripts/local-ci.sh --all
```

### Runtime Dependencies (Desktop)

- **macOS (`Pullclip/`)**: Uses `yt-dlp` and `ffmpeg` (auto-discovered from app bundle, `src/pullclip/bin/`, `/opt/homebrew/bin`, `/usr/local/bin`, or `PATH`, or configurable in Settings).
- **Windows (`PullclipWindows/`)**: Uses `yt-dlp.exe` and `ffmpeg.exe` (auto-discovered from app directory, `PATH`, or configurable in Settings). Supports `--startup-smoke-test` for CI verification.
- **Android (`PullclipAndroid/`)**: Bundles `youtubedl-android` and `vendor/android/jniLibs/arm64-v8a/libffmpeg.so` directly inside the APK; supports receiving links from the system Share sheet (`ACTION_SEND`) and saving directly into system MediaStore (`Movies/Pullclip`, `Music/Pullclip`, `Pictures/Pullclip`).

## Legacy Python CLI / LAN Server

The original Python backend remains available under `src/pullclip/` for headless CLI or LAN web usage:

```bash
./run.sh
```
