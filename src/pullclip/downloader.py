"""Core logic: probe links, download with yt-dlp, convert clips to GIF with ffmpeg."""

import math
import os
import re
import shutil
import ssl
import subprocess
import threading
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path
from urllib.parse import unquote, urlparse

import yt_dlp
from yt_dlp.utils import DownloadCancelled

from .telegram import fetch_telegram_post, is_telegram_host, parse_telegram_url

GIF_WARN_SECONDS = 30
GIF_WIDTHS = (320, 480, 640)
GIF_FPS = (10, 15, 20)
QUALITIES = ('best', '1080', '720', '480')
MODES = ('video', 'audio', 'gif')

APP_DIR = Path(__file__).resolve().parent
# ASCII only: Bilibili/Chinese share text runs words straight into the link ("…https://b23.tv/abc哔哩哔哩").
_URL_RE = re.compile(r'https?://[^\s<>"\'\u0080-\U0010ffff]+')
_AUDIO_ONLY_EXTS = frozenset({'m4a', 'mp3', 'aac', 'opus', 'ogg', 'oga', 'flac', 'wav', 'wma'})
_NON_VIDEO_EXTS = _AUDIO_ONLY_EXTS | frozenset({'mhtml', 'jpg', 'jpeg', 'png', 'webp', 'vtt', 'srt', 'ass'})
_INVALID_FILENAME_RE = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
_HTTP_UA = ('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
            'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36')
_ITEM_FIELDS = ('title', 'uploader', 'duration', 'thumbnail', 'heights',
                'vertical', 'gif_ok', 'native_gif', 'gif_kind', 'audio_only')


# ---------- environment ----------

def is_termux():
    return 'com.termux' in os.environ.get('PREFIX', '')


def default_output_dir():
    if os.environ.get('VDL_OUT'):
        return Path(os.environ['VDL_OUT']).expanduser()
    home = Path.home()
    if is_termux():
        shared = home / 'storage' / 'downloads'  # created by `termux-setup-storage`
        if shared.is_dir():
            return shared / 'Pullclip'
    return home / 'Downloads' / 'Pullclip'


def find_tool(name):
    """Look for a binary in ./bin, next to the app, on PATH, then common Homebrew dirs."""
    exe = name + ('.exe' if os.name == 'nt' else '')
    for cand in (APP_DIR / 'bin' / exe, APP_DIR / exe):
        if cand.is_file():
            return str(cand)
    found = shutil.which(name)
    if found:
        return found
    for d in ('/opt/homebrew/bin', '/usr/local/bin'):  # apps launched from Finder lack brew's PATH
        cand = Path(d) / name
        if cand.is_file():
            return str(cand)
    return None


def detect_js_runtime():
    """yt-dlp needs a JS runtime to unlock most YouTube formats. Returns (name, path) or (None, None)."""
    for name in ('deno', 'node', 'bun'):
        path = find_tool(name)
        if path:
            return name, path
    return None, None


# ---------- pure helpers ----------

def extract_url(text):
    """Pull the first http(s) URL out of pasted text (mobile share sheets add extra words)."""
    m = _URL_RE.search(text or '')
    return m.group(0).rstrip('.,;)]}') if m else None


def classify_site(url):
    host = re.sub(r'^https?://', '', url or '').split('/')[0].split(':')[0].lower()
    host = host.removeprefix('www.').removeprefix('m.').removeprefix('mobile.')
    if host in ('youtube.com', 'youtu.be', 'music.youtube.com', 'youtube-nocookie.com'):
        return 'youtube'
    if host in ('x.com', 'twitter.com', 'fixupx.com', 'fxtwitter.com', 'vxtwitter.com'):
        return 'x'
    if host in ('bilibili.com', 'b23.tv', 'bilibili.tv', 'space.bilibili.com') or host.endswith('.bilibili.com'):
        return 'bilibili'
    if is_telegram_host(host):
        return 'telegram'
    return 'other'


def is_direct_gif_url(url):
    """True if url is an http(s) URL whose path ends in .gif (case-insensitive, ignoring query/fragment)."""
    if not url:
        return False
    parsed = urlparse(url.strip())
    if parsed.scheme.lower() not in ('http', 'https') or not parsed.netloc:
        return False
    return unquote(parsed.path or '').lower().endswith('.gif')


def _parse_seconds(value):
    if value is None or isinstance(value, bool):
        return None
    if isinstance(value, str) and not value.strip():
        return None
    try:
        f = float(value)
    except (TypeError, ValueError):
        return None
    return f if math.isfinite(f) else None


def clamp_range(start, end, duration=None):
    """Parse and clamp (start, end) seconds to [0, duration]. Non-numeric values become None."""
    s = _parse_seconds(start)
    e = _parse_seconds(end)
    dur = _parse_seconds(duration)
    if dur is not None and dur <= 0:
        dur = None
    if s is not None:
        s = max(0.0, s)
    if e is not None and dur is not None:
        e = min(e, dur)
    if s is not None and e is not None and e <= s:
        raise ValueError('End time must be after start time.')
    if s is None and e is not None and e <= 0:
        raise ValueError('End time must be after start time.')
    if dur is not None and s is not None and s >= dur:
        raise ValueError('Start time must be before video end.')
    return s, e


def gif_eligible(duration):
    return duration is not None and duration > 0


def _is_x_info(info, site):
    if site == 'x':
        return True
    ext_key = (info.get('extractor_key') or info.get('extractor') or '').lower()
    if ext_key == 'twitter' or ext_key.startswith('twitter:'):
        return True
    return classify_site(info.get('webpage_url')) == 'x'


def summarize_info(info, site=None):
    # "1080p" means the short side, so a 1080x1920 Short counts as 1080 (matches yt-dlp's res sort).
    formats = info.get('formats') or []
    heights = sorted({min(f['height'], f.get('width') or f['height']) for f in formats
                      if f.get('height') and f.get('vcodec') != 'none'}, reverse=True)
    has_video = any(
        f.get('vcodec') != 'none' and (f.get('ext') or '').lower() not in _NON_VIDEO_EXTS
        for f in formats
    )
    if not formats and info.get('url') and info.get('vcodec') != 'none':
        if (info.get('ext') or '').lower() not in _NON_VIDEO_EXTS:
            has_video = True
    has_audio = any(
        (f.get('acodec') not in (None, 'none'))
        or (f.get('vcodec') == 'none' and f.get('acodec') != 'none')
        for f in formats
    )
    has_tweet_video = any('/tweet_video/' in (f.get('url') or '') for f in formats)
    is_x_gif = has_video and (has_tweet_video or (_is_x_info(info, site) and not has_audio))
    native_gif = bool(is_x_gif)
    gif_kind = 'x' if is_x_gif else None
    gif_ok = (has_video and not info.get('is_live')) or native_gif

    thumb = info.get('thumbnail')
    if not thumb and info.get('thumbnails'):
        thumb = info['thumbnails'][-1].get('url')
    if thumb and thumb.startswith('http://'):
        thumb = 'https://' + thumb[7:]  # Bilibili hands out http:// links; Android's WebView blocks those
    duration = info.get('duration')
    return {
        'title': info.get('title') or info.get('id') or 'Untitled',
        'uploader': info.get('uploader') or info.get('channel') or '',
        'duration': duration,
        'thumbnail': thumb,
        'heights': heights,
        'vertical': bool(info.get('width') and info.get('height') and info['height'] > info['width']),
        'gif_ok': gif_ok,
        'native_gif': native_gif,
        'gif_kind': gif_kind,
        'audio_only': bool(not has_video and has_audio),
    }


def format_options(mode, quality, has_ffmpeg):
    """yt-dlp format/sort options for a mode. Prefers H.264 + AAC so files play everywhere."""
    height = None if quality == 'best' else int(quality)
    res = [f'res:{height}'] if height else ['res']
    if mode == 'audio':
        # M4A (AAC): plays everywhere and YouTube/X/Bilibili serve it natively, so usually no re-encode.
        return {'format': 'ba[ext=m4a]/ba/b', 'format_sort': ['acodec:m4a']}
    if mode == 'gif':
        # Codec before resolution: Bilibili often serves AV1 too, which our minimal ffmpeg can't decode.
        return {'format': 'bv*/b', 'format_sort': ['vcodec:h264', 'res:720']}
    if not has_ffmpeg:
        # Can't merge separate streams; take the best single file that has both.
        return {'format': 'b', 'format_sort': res + ['vcodec:h264']}
    sort = res + ['acodec:m4a'] if height is None else res + ['vcodec:h264', 'acodec:m4a']
    return {'format': 'bv*+ba/b', 'format_sort': sort, 'merge_output_format': 'mp4'}


def _fmt_sec(v):
    s = f'{v:.3f}'.rstrip('0').rstrip('.')
    return s or '0'


def gif_command(ffmpeg, src, dst, fps=15, size=480, start=None, end=None):
    # `size` caps the longest side (never upscales), so a vertical 1080x1920 Short becomes 270x480
    # rather than 480x853 -- about a third of the pixels, and a much lighter GIF.
    scale = f"scale=w='min({size},iw)':h='min({size},ih)':force_original_aspect_ratio=decrease:flags=lanczos"
    vf = (f"fps={fps},{scale},split[a][b];"
          "[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle")
    cmd = [ffmpeg, '-hide_banner', '-loglevel', 'error', '-nostdin', '-y']
    s = _parse_seconds(start)
    e = _parse_seconds(end)
    if s is not None and s > 0:
        cmd.extend(['-ss', _fmt_sec(s)])
    if e is not None:
        span = e - (s if s is not None and s > 0 else 0.0)
        if span <= 0:
            raise ValueError('End time must be after start time.')
        cmd.extend(['-t', _fmt_sec(span)])
    cmd.extend(['-i', str(src), '-vf', vf, '-loop', '0', '-progress', 'pipe:1', str(dst)])
    return cmd


# ---------- engine ----------

class Engine:
    def __init__(self, out_dir=None, max_parallel=2, host=None):
        from .host import DesktopHost
        self.host = host or DesktopHost()
        self.out_dir = Path(out_dir or self.host.out_dir() or default_output_dir()).expanduser()
        self.out_dir.mkdir(parents=True, exist_ok=True)
        self.ffmpeg = None
        self.ffmpeg_ready = threading.Event()
        threading.Thread(target=self._find_ffmpeg, daemon=True).start()  # Android unpacks it on first run
        self.js_name, self.js_path = detect_js_runtime()
        self.jobs = {}
        self._direct_gif_urls = {}
        self._lock = threading.Lock()
        self._slots = threading.Semaphore(max_parallel)

    def _find_ffmpeg(self):
        try:
            self.ffmpeg = self.host.ffmpeg() or find_tool('ffmpeg')
        finally:
            self.ffmpeg_ready.set()

    def _remember_direct_gif(self, url):
        with self._lock:
            self._direct_gif_urls.pop(url, None)
            self._direct_gif_urls[url] = True
            if len(self._direct_gif_urls) > 256:
                self._direct_gif_urls.pop(next(iter(self._direct_gif_urls)))

    def status(self):
        self.ffmpeg_ready.wait(30)
        return {
            'ffmpeg': bool(self.ffmpeg),
            'js_runtime': self.js_name,
            'out_dir': str(self.out_dir),
            'yt_dlp': yt_dlp.version.__version__,
            'platform': 'android' if is_termux() else self.host.platform,
            'gif_warn_seconds': GIF_WARN_SECONDS,
        }

    def _base_opts(self, cookies_browser=None):
        opts = {
            'quiet': True, 'no_warnings': True, 'noprogress': True,
            'noplaylist': True, 'playlistend': 10,
            'windowsfilenames': True,
            'concurrent_fragment_downloads': 4,
            'socket_timeout': 20,
            'retries': 3,
        }
        if self.ffmpeg:
            opts['ffmpeg_location'] = self.ffmpeg
        if self.js_name:
            opts['js_runtimes'] = {self.js_name: {'path': self.js_path}}
        if cookies_browser:
            opts['cookiesfrombrowser'] = (cookies_browser,)
        return opts

    # --- probe ---

    def probe(self, text, cookies_browser=None):
        url = extract_url(text)
        if not url:
            raise ValueError('That doesn\'t look like a link.')
        site = classify_site(url)
        if site == 'telegram':
            parsed, items = fetch_telegram_post(url, ssl_context=_ssl_context(), user_agent=_HTTP_UA)
            return {
                'url': parsed['canonical_url'],
                'site': 'telegram',
                'items': [{k: it[k] for k in _ITEM_FIELDS} for it in items],
            }
        cd = final_url = None
        is_gif_file = is_direct_gif_url(url)
        if not is_gif_file and site == 'other':
            is_gif_file, cd, final_url = _probe_gif_headers(url)
        if is_gif_file:
            self._remember_direct_gif(url)
            return {
                'url': url,
                'site': site,
                'items': [{
                    'title': _gif_title_from_url(url, cd=cd, final_url=final_url),
                    'uploader': '',
                    'duration': None,
                    'thumbnail': url,
                    'heights': [],
                    'vertical': False,
                    'gif_ok': True,
                    'native_gif': True,
                    'gif_kind': 'file',
                    'audio_only': False,
                }],
            }
        with yt_dlp.YoutubeDL(self._base_opts(cookies_browser)) as ydl:
            info = ydl.extract_info(url, download=False)
        info = yt_dlp.YoutubeDL.sanitize_info(info)
        entries = [e for e in (info.get('entries') or []) if e] if info.get('_type') == 'playlist' else [info]
        if not entries:
            raise ValueError('No video found at that link.')
        return {'url': url, 'site': site, 'items': [summarize_info(e, site=site) for e in entries]}

    # --- jobs ---

    def start(self, params):
        url = extract_url(params.get('url', ''))
        mode = params.get('mode', 'video')
        quality = str(params.get('quality', 'best'))
        if not url:
            raise ValueError('Missing link.')
        if classify_site(url) == 'telegram':
            parse_telegram_url(url)
        if mode not in MODES:
            raise ValueError('Unknown mode.')
        if quality not in QUALITIES:
            quality = 'best'
        with self._lock:
            known_direct = url in self._direct_gif_urls
        is_direct_gif = mode == 'gif' and (
            is_direct_gif_url(url) or params.get('gif_kind') == 'file' or known_direct
        )
        self.ffmpeg_ready.wait(30)
        if mode == 'gif' and not is_direct_gif and not self.ffmpeg:
            raise ValueError('GIF conversion needs ffmpeg installed.')
        if mode == 'gif' and not is_direct_gif:
            start, end = clamp_range(params.get('start'), params.get('end'), _parse_seconds(params.get('duration')))
        else:
            start, end = None, None
        job = Job(url=url, mode=mode, quality=quality,
                  item=max(0, int(params.get('item') or 0)),
                  fps=_pick(params.get('fps'), GIF_FPS, 15),
                  width=_pick(params.get('width'), GIF_WIDTHS, 480),
                  cookies_browser=params.get('cookies_browser') or None,
                  title=params.get('title') or url, thumbnail=params.get('thumbnail'),
                  start=start, end=end, is_direct_gif=is_direct_gif)
        with self._lock:
            self.jobs[job.id] = job
        threading.Thread(target=self._run, args=(job,), daemon=True).start()
        return job.to_dict()

    def list_jobs(self):
        with self._lock:
            return [j.to_dict() for j in sorted(self.jobs.values(), key=lambda j: j.created, reverse=True)]

    def cancel(self, job_id):
        job = self.jobs.get(job_id)
        if job:
            job.cancel.set()

    def remove(self, job_id):
        with self._lock:
            job = self.jobs.get(job_id)
            if job and job.status in ('done', 'error', 'cancelled'):
                del self.jobs[job_id]

    def job_ref(self, job_id):
        """Where a finished job's file lives (a path on desktop, a content:// URI on Android)."""
        job = self.jobs.get(job_id)
        return job.ref if job and job.status == 'done' else None

    def file_path(self, name):
        """Resolve a served file name, refusing anything outside the output folder."""
        path = (self.out_dir / name).resolve()
        if path.parent != self.out_dir.resolve() or not path.is_file():
            return None
        return path

    def _run(self, job):
        with self._slots:
            if job.cancel.is_set():
                job.status = 'cancelled'
                return
            try:
                if job.is_direct_gif:
                    self._download_direct_gif(job)
                elif classify_site(job.url) == 'telegram':
                    self._download_telegram(job)
                    if job.mode == 'gif':
                        self._to_gif(job)
                else:
                    self._download(job)
                    if job.mode == 'gif':
                        self._to_gif(job)
                path = self.out_dir / job.files[0]
                job.size = path.stat().st_size
                saved = self.host.export(path, job.mode)
                job.location, job.ref = saved['location'], saved['ref']
                job.status, job.progress = 'done', 100
            except DownloadCancelled:
                job.status = 'cancelled'
            except Exception as e:  # surfaced to the UI
                job.status = 'cancelled' if job.cancel.is_set() else 'error'
                job.error = _clean_error(e)
            finally:
                shutil.rmtree(self.out_dir / f'.partial-{job.id}', ignore_errors=True)

    def _stream_to_file(self, url, dest_path, job, reject_text=False):
        req = urllib.request.Request(url, headers={'User-Agent': _HTTP_UA})
        with urllib.request.urlopen(req, timeout=20, context=_ssl_context()) as resp:
            if job.cancel.is_set():
                raise DownloadCancelled()
            if reject_text:
                ctype = (resp.headers.get_content_type() or '').lower()
                if ctype.startswith('text/'):
                    raise RuntimeError(f'Expected GIF file, got {ctype}.')
            try:
                total = int(resp.headers.get('Content-Length') or 0) or None
            except ValueError:
                total = None
            job.status = 'downloading'
            downloaded = 0
            t0 = time.monotonic()
            with open(dest_path, 'wb') as out:
                while True:
                    if job.cancel.is_set():
                        raise DownloadCancelled()
                    chunk = resp.read(64 * 1024)
                    if not chunk:
                        break
                    out.write(chunk)
                    downloaded += len(chunk)
                    if total:
                        job.progress = min(99.0, downloaded / total * 100)
                    elapsed = time.monotonic() - t0
                    if elapsed > 0.1:
                        speed = downloaded / elapsed
                        job.speed = speed
                        if total and speed > 0:
                            job.eta = max(0, int((total - downloaded) / speed))
            job.speed = job.eta = None
            return resp.headers, resp.geturl()

    def _download_direct_gif(self, job):
        job.status, job.progress = 'starting', 0.0
        part_dir = self.out_dir / f'.partial-{job.id}'
        part_dir.mkdir(parents=True, exist_ok=True)
        part_file = part_dir / 'download.gif'
        headers, final_url = self._stream_to_file(job.url, part_file, job, reject_text=True)
        cd = headers.get('Content-Disposition')
        if job.cancel.is_set():
            raise DownloadCancelled()
        if not part_file.is_file() or part_file.stat().st_size == 0:
            raise RuntimeError('Downloaded GIF is empty.')
        raw_name = _cd_filename(cd) or unquote(Path(urlparse(final_url or job.url).path).name)
        if not raw_name or raw_name.lower() == '.gif':
            raw_name = unquote(Path(urlparse(job.url).path).name)
        if not raw_name or raw_name.lower() == '.gif':
            raw_name = job.title if not job.title.startswith(('http://', 'https://')) else ''
        filename = _sanitize_filename(raw_name, '.gif', default='animation')
        if job.title == job.url:
            job.title = Path(filename).stem
        with self._lock:
            dest = _unique_path(self.out_dir, filename)
            shutil.move(str(part_file), str(dest))
        job.files = [dest.name]

    def _download_telegram(self, job):
        job.status, job.progress = 'starting', 0.0
        parsed, items = fetch_telegram_post(job.url, ssl_context=_ssl_context(), user_agent=_HTTP_UA)
        item = items[job.item] if 0 <= job.item < len(items) else items[0]
        if item['audio_only'] and job.mode in ('video', 'gif'):
            raise ValueError('This Telegram post is a voice message — choose Audio mode.')
        if job.mode == 'audio' and not item['audio_only'] and not self.ffmpeg:
            raise ValueError('Audio extraction from Telegram videos needs ffmpeg installed.')

        job.title = item['title'] or job.title
        job.duration = item['duration']
        if job.mode == 'gif':
            job.start, job.end = clamp_range(job.start, job.end, job.duration)

        part_dir = self.out_dir / f'.partial-{job.id}'
        part_dir.mkdir(parents=True, exist_ok=True)
        part_file = part_dir / f"media.{item['ext']}"
        self._stream_to_file(item['media_url'], part_file, job)
        if job.cancel.is_set():
            raise DownloadCancelled()
        if not part_file.is_file() or part_file.stat().st_size == 0:
            raise RuntimeError('Downloaded file is empty.')

        tag = f"[tg-{parsed['channel']}-{item['id']}]"
        raw_title = _INVALID_FILENAME_RE.sub('_', (item['title'] or '').strip()).strip(' .')
        if len(raw_title) > 80:
            raw_title = raw_title[:80].rstrip(' .')
        stem = f'{raw_title} {tag}' if raw_title else tag

        if job.mode == 'audio':
            if self.ffmpeg:
                job.status, job.progress = 'processing', 0.0
                audio_out = part_dir / 'audio.m4a'
                cmd = [
                    self.ffmpeg, '-hide_banner', '-loglevel', 'error', '-nostdin', '-y',
                    '-i', str(part_file), '-vn', '-c:a', 'aac', '-b:a', '160k',
                    '-progress', 'pipe:1', str(audio_out),
                ]
                with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as proc:
                    for line in proc.stdout:
                        if job.cancel.is_set():
                            proc.kill()
                            break
                        if line.startswith('out_time_us=') and job.duration:
                            try:
                                job.progress = min(99, int(line.split('=')[1]) / 1e6 / job.duration * 100)
                            except ValueError:
                                pass
                    err = proc.stderr.read()
                part_file.unlink(missing_ok=True)
                if job.cancel.is_set():
                    audio_out.unlink(missing_ok=True)
                    raise DownloadCancelled()
                if proc.returncode != 0 or not audio_out.is_file():
                    low = err.lower()
                    if 'does not contain any stream' in low or 'matches no streams' in low:
                        raise RuntimeError('This Telegram clip has no audio track.')
                    raise RuntimeError('Audio extraction failed: ' + (err.strip().splitlines() or ['unknown error'])[-1])
                final_part, ext = audio_out, '.m4a'
            else:
                final_part, ext = part_file, f".{item['ext']}"
        else:
            final_part, ext = part_file, f".{item['ext']}"

        filename = _sanitize_filename(stem, ext, default=tag, max_len=160)
        if job.mode == 'gif':
            src_part = part_dir / filename
            if final_part != src_part:
                shutil.move(str(final_part), str(src_part))
            job.files = [f'.partial-{job.id}/{filename}']
        else:
            with self._lock:
                dest = _unique_path(self.out_dir, filename)
                shutil.move(str(final_part), str(dest))
            job.files = [dest.name]

    def _download(self, job):
        # Extract again rather than reusing the probe: YouTube media URLs are tied to the
        # extracting session and return 403 when handed to a fresh YoutubeDL instance.
        # Note: we download the full stream rather than passing yt-dlp download_ranges because
        # our bundled minimal ffmpeg is built with --disable-network (file/pipe protocols only),
        # and copy-cuts shift timestamps unpredictably; gif_command seeks/truncates cleanly via -ss/-t.
        job.status = 'starting'
        opts = self._base_opts(job.cookies_browser)
        opts.update(format_options(job.mode, job.quality, bool(self.ffmpeg)))
        opts.update({
            'playlist_items': str(job.item + 1),  # pick one video from multi-video X posts
            # Per-job temp dir, so finishing one job never touches another's partial files.
            'paths': {'home': str(self.out_dir), 'temp': str(self.out_dir / f'.partial-{job.id}')},
            'outtmpl': '%(title).80B [%(id)s].%(ext)s',
            'progress_hooks': [job.on_progress],
            'postprocessor_hooks': [job.on_postprocess],
        })
        if job.mode == 'audio' and self.ffmpeg:
            opts['postprocessors'] = [{'key': 'FFmpegExtractAudio', 'preferredcodec': 'm4a'}]
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = ydl.extract_info(job.url, download=True)
        if info and info.get('_type') == 'playlist':
            info = next((e for e in info.get('entries') or [] if e), None)
        if not info:
            raise RuntimeError('Nothing was downloaded.')
        job.title = info.get('title') or job.title
        job.duration = info.get('duration')
        if job.mode == 'gif':
            job.start, job.end = clamp_range(job.start, job.end, job.duration)
        downloads = info.get('requested_downloads') or [info]
        path = downloads[0].get('filepath') or downloads[0].get('_filename')
        if not path or not Path(path).is_file():
            raise RuntimeError('Download finished but the file is missing.')
        job.files = [Path(path).name]

    def _to_gif(self, job):
        job.status, job.progress = 'converting', 0
        src = self.out_dir / job.files[0]
        part_dir = self.out_dir / f'.partial-{job.id}'
        part_dir.mkdir(parents=True, exist_ok=True)
        tmp_dst = part_dir / 'out.gif'
        start = job.start or 0.0
        if job.end is not None:
            total = max(0.1, job.end - start)
        elif job.duration:
            total = max(0.1, job.duration - start)
        else:
            total = 10.0
        cmd = gif_command(self.ffmpeg, src, tmp_dst, job.fps, job.width, start=job.start, end=job.end)
        with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as proc:
            for line in proc.stdout:
                if job.cancel.is_set():
                    proc.kill()
                    break
                if line.startswith('out_time_us='):
                    try:
                        job.progress = min(99, int(line.split('=')[1]) / 1e6 / total * 100)
                    except ValueError:
                        pass
            err = proc.stderr.read()
        src.unlink(missing_ok=True)  # the GIF is the deliverable; drop the intermediate video
        if job.cancel.is_set():
            tmp_dst.unlink(missing_ok=True)
            raise DownloadCancelled()
        if proc.returncode != 0 or not tmp_dst.is_file():
            raise RuntimeError('GIF conversion failed: ' + (err.strip().splitlines() or ['unknown error'])[-1])
        with self._lock:
            dst = _unique_path(self.out_dir, src.with_suffix('.gif').name)
            shutil.move(str(tmp_dst), str(dst))
        job.files = [dst.name]


class Job:
    def __init__(self, url, mode, quality, item, fps, width, cookies_browser, title, thumbnail,
                 start=None, end=None, is_direct_gif=False):
        self.id = uuid.uuid4().hex[:10]
        self.url, self.mode, self.quality, self.item = url, mode, quality, item
        self.fps, self.width, self.cookies_browser = fps, width, cookies_browser
        self.title, self.thumbnail = title, thumbnail
        self.start, self.end, self.is_direct_gif = start, end, is_direct_gif
        self.status = 'queued'
        self.progress = 0.0
        self.speed = self.eta = None
        self.files, self.error, self.duration, self.size = [], None, None, None
        self.location = self.ref = None
        self.created = time.time()
        self.cancel = threading.Event()
        self._streams = []

    def on_progress(self, d):
        if self.cancel.is_set():
            raise DownloadCancelled()
        if d['status'] == 'downloading':
            self.status = 'downloading'
            name = d.get('filename')
            if name not in self._streams:
                self._streams.append(name)
            parts = len(d.get('info_dict', {}).get('requested_formats') or [None])
            idx = min(self._streams.index(name), parts - 1)
            total = d.get('total_bytes') or d.get('total_bytes_estimate')
            frac = (d.get('downloaded_bytes') or 0) / total if total else 0
            self.progress = min(99.0, (idx + min(frac, 1)) / parts * 100)
            self.speed, self.eta = d.get('speed'), d.get('eta')
        elif d['status'] == 'finished':
            self.speed = self.eta = None

    def on_postprocess(self, d):
        if d['status'] == 'started' and d.get('postprocessor') in ('Merger', 'ExtractAudio', 'FixupM3u8', 'FixupM4a'):
            self.status = 'processing'

    def to_dict(self):
        return {
            'id': self.id, 'url': self.url, 'title': self.title, 'thumbnail': self.thumbnail,
            'mode': self.mode, 'quality': self.quality, 'item': self.item, 'fps': self.fps, 'width': self.width,
            'start': self.start, 'end': self.end,
            'status': self.status,
            'progress': round(self.progress, 1), 'speed': self.speed, 'eta': self.eta,
            'files': self.files, 'size': self.size, 'location': self.location, 'error': self.error,
        }


def _ssl_context():
    try:
        import certifi
        return ssl.create_default_context(cafile=certifi.where())
    except ImportError:
        return ssl.create_default_context()


def _probe_gif_headers(url):
    """Check via HEAD (falling back to GET) if a URL serves image/gif."""
    ctx = _ssl_context()
    for method in ('HEAD', 'GET'):
        req = urllib.request.Request(url, method=method, headers={'User-Agent': _HTTP_UA})
        try:
            with urllib.request.urlopen(req, timeout=10, context=ctx) as resp:
                ctype = (resp.headers.get_content_type() or '').lower()
                return ctype == 'image/gif', resp.headers.get('Content-Disposition'), resp.geturl()
        except urllib.error.HTTPError as e:
            if method == 'HEAD' and e.code in (400, 403, 405, 501):
                continue
            return False, None, None
        except Exception:
            return False, None, None
    return False, None, None


def _cd_filename(cd):
    if not cd:
        return None
    m = re.search(r"filename\*\s*=\s*(?:UTF-8''|utf-8'')([^;\r\n]+)", cd)
    if m:
        return unquote(m.group(1).strip().strip('"\''))
    m = re.search(r'filename\s*=\s*"([^"]+)"|filename\s*=\s*([^;\r\n]+)', cd)
    if m:
        return (m.group(1) or m.group(2) or '').strip().strip('"\'')
    return None


def _gif_title_from_url(url, cd=None, final_url=None):
    cd_name = _cd_filename(cd)
    if cd_name:
        stem = Path(cd_name).stem.strip()
        if stem:
            return stem
    for candidate in (final_url, url):
        if not candidate:
            continue
        path_name = unquote(Path(urlparse(candidate).path).name).strip()
        if path_name:
            stem = path_name[:-4] if path_name.lower().endswith('.gif') else Path(path_name).stem
            if stem:
                return stem
    return urlparse(url).netloc or 'GIF'


def _sanitize_filename(name, ext='.gif', default='animation', max_len=120):
    ext = ext if ext.startswith('.') else f'.{ext}'
    name = _INVALID_FILENAME_RE.sub('_', (name or '').strip()).strip(' .')
    name = Path(name).name if name else ''
    if name.lower().endswith(ext.lower()):
        stem = name[:-len(ext)]
    elif ext.lower() == '.gif':
        stem = Path(name).stem if name else ''
    else:
        stem = name
    stem = stem.strip(' .')
    if not stem or stem in ('.', '..'):
        stem = default
    if len(stem) > max_len:
        stem = stem[:max_len].rstrip(' .')
    return f'{stem}{ext}'


def _unique_path(folder, filename):
    base = Path(filename)
    stem, suffix = base.stem, base.suffix
    cand = folder / filename
    n = 1
    while cand.exists():
        cand = folder / f'{stem} ({n}){suffix}'
        n += 1
    return cand


def _pick(value, allowed, default):
    try:
        value = int(value)
    except (TypeError, ValueError):
        return default
    return value if value in allowed else default


def _clean_error(e):
    msg = re.sub(r'\x1b\[[0-9;]*m', '', str(e)).removeprefix('ERROR: ').strip()
    msg = re.sub(r'^\[[\w:]+\] [\w-]+: ', '', msg)  # drop "[youtube] abc123: " prefix
    if 'Sign in to confirm' in msg or 'login' in msg.lower() or 'NSFW' in msg:
        msg += ' — try enabling "Use browser cookies" in settings.'
    return msg[:400] or e.__class__.__name__
