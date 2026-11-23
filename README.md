# Pullclip

[![CI](https://github.com/SEANPNEX/pullclip/actions/workflows/ci.yml/badge.svg)](https://github.com/SEANPNEX/pullclip/actions/workflows/ci.yml)
[![Build apps](https://github.com/SEANPNEX/pullclip/actions/workflows/build.yml/badge.svg)](https://github.com/SEANPNEX/pullclip/actions/workflows/build.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A small video downloader for **YouTube** (including **Shorts**), **X / Twitter**, **Bilibili** and **Telegram**.
Save as MP4, M4A audio, or an animated **GIF** (any clip range, plus X/Telegram GIF posts and direct `.gif` links).

Native apps for **macOS**, **Windows** and **Android**. Everything runs on your device: the app embeds
[yt-dlp](https://github.com/yt-dlp/yt-dlp) and a minimal ffmpeg, and shows its UI in the system WebView.

## Download

Grab the latest installers from [GitHub Releases](https://github.com/SEANPNEX/pullclip/releases/latest):

| Platform | Package | Size |
| --- | --- | --- |
| macOS 12+ (Apple Silicon / Intel) | `Pullclip-*-macOS-arm64.dmg` / `Pullclip-*-macOS-x86_64.dmg` | 22 MB |
| Windows 10/11 (x64) | `Pullclip-*.msi` installer or `Pullclip-*.zip` portable | 20 MB / 24 MB |
| Android 10+ (arm64) | `Pullclip-*.debug.apk` | 33 MB |

## Using it

1. Paste a link (Paste button, or paste into the box — it fetches automatically).
   On Android you can also **Share → Pullclip** from the YouTube, X, Bilibili or Telegram app.
2. Pick **Video** (Best / 1080p / 720p / 480p, MP4), **Audio** (M4A) or **GIF** (optional start/end clip range,
   width + fps — or save X/Telegram GIF posts and direct `.gif` links).
3. Download. Open the file or show it in its folder when done.

Where files go: `~/Downloads/Pullclip` on macOS/Windows; on Android, **Movies/Pullclip** (video),
**Pictures/Pullclip** (GIF) and **Music/Pullclip** (audio), so they appear in your gallery.

Posts with several videos (X) show a picker. For login-only or age-restricted posts on desktop,
open Settings → **Use browser cookies** and pick the browser you're signed into.

**Bilibili:** `bilibili.com/video/…` and `b23.tv` short links both work, including the app's share text.
For multi-part videos (分P), copy the link of the part you want (it ends in `?p=N`); a link without
`?p=` downloads part 1. Without signing in, Bilibili serves 480p–1080p depending on the video; use
browser cookies (desktop) for higher qualities or member-only videos. Paid or region-locked anime and
courses (番剧/课堂) won't download.

**Telegram:** Public channel and group post links (`t.me/…`, `t.me/s/…`, `telegram.me/…`, `telegram.dog/…`)
are supported for videos, GIFs/animations, round video notes, voice messages, and multi-video albums.
Private channels/chats (`t.me/c/…`), invite links, and videos larger than ~20 MB (Telegram's web embed limit)
aren't available via post links.

The apps keep yt-dlp up to date themselves (checked daily, applied on next launch), since YouTube
and X change often.

## Installing builds

- **macOS:** open the `.dmg`, drag Pullclip to Applications. Builds are ad-hoc signed, so the first time
  right-click the app → **Open** (or run `xattr -dr com.apple.quarantine /Applications/Pullclip.app`).
  Sign with your Developer ID to avoid this (see below).
- **Windows:** run the `.msi`, or unzip the portable `.zip` and run `Pullclip.exe`. SmartScreen may warn
  about an unsigned app → **More info → Run anyway**. Uses the Edge WebView2 runtime that ships with Windows 10/11.
- **Android:** copy the `.apk` to the phone and open it (allow "install unknown apps" for your file
  manager or browser when asked).

## Building

All builds use [BeeWare Briefcase](https://briefcase.readthedocs.io), configured in `pyproject.toml`.
Each script creates a private `.buildenv` with Briefcase on first run. Needs Python 3.10+.

| Target | Run on | Command | Output |
| --- | --- | --- | --- |
| macOS | a Mac (builds for its own CPU) | `scripts/build_macos.sh` | `dist/Pullclip-1.1.0.dmg` |
| Windows | Windows (ffmpeg via WSL) | `scripts\build_windows.ps1` | `dist\Pullclip-1.1.0.msi` |
| Android | macOS or Linux | `scripts/build_android.sh` | `dist/Pullclip-1.1.0.debug.apk` |
| All | GitHub Actions | push a `v*` tag or run **Build apps** | Tests, builds all platforms, and publishes a GitHub Release on `v*` tags |

**ffmpeg.** `scripts/build_ffmpeg.sh <macos|linux|windows|android>` compiles ffmpeg from source with only
what Pullclip uses (H.264/HEVC/VP9/AAC/Opus decoding, GIF + AAC encoding, MP4/WebM, palette filters).
The result is a few MB instead of the usual 80–130 MB, and has no dependencies. Build scripts call it
automatically when the binary is missing.

- macOS: needs Xcode command-line tools (`xcode-select --install`); `nasm` only for Intel Macs.
- Windows: `ffmpeg.exe` is cross-compiled on Linux/WSL with `sudo apt install build-essential mingw-w64 nasm`.
- Android: needs the NDK; `build_android.sh` installs it into Briefcase's Android SDK. Briefcase downloads
  a JDK and the Android SDK on first run and asks you to accept Google's SDK licenses.

**Signing (optional).**
macOS: `SIGN_ID="Developer ID Application: Your Name (TEAMID)" scripts/build_macos.sh`.
Android Play Store: `scripts/build_android.sh aab`, then sign the bundle with your upload key.

**Icons** come from `icons/pullclip.svg`; regenerate with `scripts/make_icons.sh` (needs `rsvg-convert` and ImageMagick).

## Running from source (no build)

```bash
./run.sh
```

On Windows double-click `run.bat`. This opens the same UI in your browser, using a local `.venv` and
your system ffmpeg (`brew install ffmpeg` / `winget install Gyan.FFmpeg`). Options:

```
./run.sh --lan          # let phones on your Wi-Fi use it (prints a link with an access token)
./run.sh --out DIR      # different download folder
./run.sh --update       # update yt-dlp now
```

Dev mode for the native window: `PYTHONPATH=src .buildenv/bin/python -m pullclip` (after any build script
has created `.buildenv`, plus `pip install toga-cocoa` or `toga-winforms`).

Tests: `python -m unittest discover -s tests`

## How it fits together

| Path | What it does |
| --- | --- |
| `src/pullclip/app.py` | Native app: starts the engine + local server, shows the UI in a WebView window |
| `src/pullclip/server.py` | Local HTTP API (stdlib only), also runnable on its own (`python -m pullclip.server`) |
| `src/pullclip/downloader.py` | Probing, downloads, GIF conversion (yt-dlp + ffmpeg) |
| `src/pullclip/host.py` | Per-platform bits: open/reveal files, clipboard, Android MediaStore + share intent |
| `src/pullclip/updater.py` | Daily yt-dlp update check for packaged apps (hash-verified wheels from PyPI) |
| `src/pullclip/web/index.html` | The whole UI — one file |
| `scripts/` | Build scripts; `.github/workflows/ci.yml` runs tests on push/PR and `build.yml` builds & releases on `v*` tags |

## License

Pullclip's own source code is released under the [MIT License](LICENSE).

Packaged builds bundle third-party open-source components — see [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt)
for full license texts (including FFmpeg under LGPL-2.1+, built without GPL components). The exact FFmpeg
source archive used for each release is attached to the corresponding [GitHub Release](https://github.com/SEANPNEX/pullclip/releases).

## Notes

- The local server only listens on `127.0.0.1` and requires a random per-launch token, so other apps
  and websites can't use it. `--lan` (source mode only) opens it to your network — use trusted networks.
- Download only content you have the right to save, and respect the platforms' terms.
