# Pullclip Architecture Context

Pullclip is a native cross-platform media downloader (YouTube/Shorts, X/Twitter, Bilibili, public Telegram posts, direct `.gif` links) supporting MP4 video (quality selection), M4A audio, and animated GIF conversion with size/fps/clip-range trimming, concurrent queue management, and bilingual (`en` / `zh-Hans`) localization.

## Repository Layout

| Directory | Platform | Stack | Tests |
|---|---|---|---|
| `Pullclip/` | macOS 14+ | Swift 5/6, SwiftUI (`@Observable`), `Foundation.Process` (`yt-dlp` + `ffmpeg`), `PBXFileSystemSynchronizedRootGroup` `.xcodeproj` | `PullclipTests` (XCTest) |
| `PullclipWindows/` | Windows 10/11 | C# / .NET 8 WPF (`net8.0-windows10.0.19041.0`), `System.Diagnostics.Process` (`yt-dlp` + `ffmpeg`), `--startup-smoke-test` | `PullclipWindows.Tests` (xUnit, dual-targeted `net8.0` for macOS/Linux + Windows) |
| `PullclipAndroid/` | Android 10+ (API 29–35) | Kotlin, Jetpack Compose, Material 3 / Material You, `youtubedl-android`, bundled `libffmpeg.so`, `MediaStore` export, `ACTION_SEND` share receiver | JUnit 4 JVM unit tests (`app/src/test`) |
| `src/pullclip/` | Legacy CLI / LAN Server | Python 3.12 + FastAPI + yt-dlp (retained for CLI and headless LAN usage) | `tests/` (pytest) |
| `vendor/android/jniLibs/` | Android Native Binaries | Pre-built minimal static `arm64-v8a/libffmpeg.so` | — |
| `scripts/local-ci.sh` | Unified Local CI | Runs Windows xUnit, Android JUnit + Debug APK, and Apple macOS Release + XCTest | — |

## Shared Core Design (Cross-Platform Parity)

All three native clients implement identical domain logic so behavior stays consistent across macOS, Windows, and Android:
- **URL Extraction & Site Classification** (`URLClassifier.swift` / `UrlClassifier.cs` / `UrlClassifier.kt`): extracts the first URL even from Chinese share text (e.g. Bilibili `b23.tv` shares with adjacent CJK characters), classifies `youtube`, `x`, `bilibili`, `telegram`, `other`, detects direct `.gif` links, clamps clip start/end ranges, constructs `yt-dlp` format selectors and `ffmpeg` two-pass `palettegen/paletteuse` GIF filtergraphs.
- **Public Telegram Extractor** (`TelegramExtractor.swift` / `TelegramExtractor.cs` / `TelegramExtractor.kt`): normalizes public `t.me` / `telegram.me` URLs (rejecting private `/c/` and invite `/+` links), fetches the public `?embed=1` page, extracts video/GIF media items, titles, durations, and aspect ratios, and resolves grouped media-album posts.
- **Native Engine & Queue** (`DownloadEngine.swift` / `DownloadEngine.cs` / `PullclipViewModel.kt`): supports concurrent downloads with per-job progress, cancellation, retry, and automatic saving to the platform's Downloads folder (`~/Downloads/Pullclip` on macOS/Windows, `Movies/Pullclip` / `Music/Pullclip` / `Pictures/Pullclip` via `MediaStore` on Android).

## Local CI Verification

Run all native checks from the repository root:
```bash
bash scripts/local-ci.sh --all
```
Or target a single platform:
```bash
bash scripts/local-ci.sh --apple
bash scripts/local-ci.sh --windows
bash scripts/local-ci.sh --android
```
