import io
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'src'))

from pullclip.downloader import (Engine, _pick, clamp_range, classify_site, extract_url, format_options,
                                 gif_command, gif_eligible, is_direct_gif_url, summarize_info)


class Helpers(unittest.TestCase):
    def test_extract_url_from_share_text(self):
        self.assertEqual(extract_url('look https://x.com/a/status/1?s=20.'), 'https://x.com/a/status/1?s=20')
        self.assertEqual(extract_url('https://youtu.be/abc'), 'https://youtu.be/abc')
        self.assertIsNone(extract_url('no link here'))
        # Bilibili app share text: Chinese brackets and words glued to the link
        self.assertEqual(extract_url('【猫咪合集-哔哩哔哩】 https://b23.tv/AbC123x'), 'https://b23.tv/AbC123x')
        self.assertEqual(extract_url('看这个https://www.bilibili.com/video/BV1xx411c7mD?p=2哈哈'),
                         'https://www.bilibili.com/video/BV1xx411c7mD?p=2')
        self.assertIsNone(extract_url(None))

    def test_classify_site(self):
        self.assertEqual(classify_site('https://www.youtube.com/shorts/abc'), 'youtube')
        self.assertEqual(classify_site('https://m.youtube.com/watch?v=abc'), 'youtube')
        self.assertEqual(classify_site('https://youtu.be/abc'), 'youtube')
        self.assertEqual(classify_site('https://x.com/u/status/1'), 'x')
        self.assertEqual(classify_site('https://mobile.twitter.com/u/status/1'), 'x')
        self.assertEqual(classify_site('https://www.bilibili.com/video/BV1xx411c7mD'), 'bilibili')
        self.assertEqual(classify_site('https://m.bilibili.com/video/BV1xx411c7mD'), 'bilibili')
        self.assertEqual(classify_site('https://b23.tv/AbC123x'), 'bilibili')
        self.assertEqual(classify_site('https://t.me/durov/551'), 'telegram')
        self.assertEqual(classify_site('https://t.me/s/durov/551'), 'telegram')
        self.assertEqual(classify_site('https://telegram.me/europa_press/613'), 'telegram')
        self.assertEqual(classify_site('https://telegram.dog/europa_press/613'), 'telegram')
        self.assertEqual(classify_site('https://vimeo.com/1'), 'other')

    def test_gif_eligible_allows_long_durations(self):
        self.assertTrue(gif_eligible(3.2))
        self.assertTrue(gif_eligible(20))
        self.assertTrue(gif_eligible(120))
        self.assertTrue(gif_eligible(3600))
        self.assertFalse(gif_eligible(None))
        self.assertFalse(gif_eligible(0))
        self.assertFalse(gif_eligible(-5))

    def test_is_direct_gif_url(self):
        self.assertTrue(is_direct_gif_url('https://example.com/anim.gif'))
        self.assertTrue(is_direct_gif_url('https://example.com/ANIM.GIF?w=480#top'))
        self.assertTrue(is_direct_gif_url(
            'https://upload.wikimedia.org/wikipedia/commons/2/2c/Rotating_earth_%28large%29.gif'))
        self.assertTrue(is_direct_gif_url('https://example.com/my%20clip.gif?token=abc'))
        self.assertFalse(is_direct_gif_url('https://example.com/anim.gifv'))
        self.assertFalse(is_direct_gif_url('https://example.com/anim.mp4'))
        self.assertFalse(is_direct_gif_url('https://x.com/u/status/1'))
        self.assertFalse(is_direct_gif_url('ftp://example.com/anim.gif'))
        self.assertFalse(is_direct_gif_url(''))
        self.assertFalse(is_direct_gif_url(None))

    def test_clamp_range(self):
        self.assertEqual(clamp_range(None, None, 60), (None, None))
        self.assertEqual(clamp_range(-5, 100, 60), (0.0, 60.0))
        self.assertEqual(clamp_range('abc', '20', 60), (None, 20.0))
        self.assertEqual(clamp_range('10', 'bad', 60), (10.0, None))
        self.assertEqual(clamp_range(True, False, 60), (None, None))
        self.assertEqual(clamp_range(12.5, 40.5, None), (12.5, 40.5))
        self.assertEqual(clamp_range(0, 15, 30), (0.0, 15.0))
        with self.assertRaises(ValueError):
            clamp_range(20, 10, 60)
        with self.assertRaises(ValueError):
            clamp_range(10, 10, 60)
        with self.assertRaises(ValueError):
            clamp_range(70, 80, 60)
        with self.assertRaises(ValueError):
            clamp_range(70, None, 60)
        with self.assertRaises(ValueError):
            clamp_range(None, 0, 60)

    def test_summarize_vertical_uses_short_side(self):
        info = {'title': 't', 'duration': 11, 'width': 1080, 'height': 1920, 'formats': [
            {'width': 1080, 'height': 1920, 'vcodec': 'avc1'},
            {'width': 720, 'height': 1280, 'vcodec': 'avc1'},
            {'height': None, 'vcodec': 'none'},
        ]}
        s = summarize_info(info)
        self.assertEqual(s['heights'], [1080, 720])
        self.assertIsNone(s['thumbnail'])
        self.assertTrue(s['vertical'])
        self.assertTrue(s['gif_ok'])
        self.assertFalse(s['native_gif'])
        self.assertIsNone(s['gif_kind'])

    def test_summarize_info_native_gif_and_gif_ok(self):
        # Long video (1 hour) is gif_ok, not native_gif
        long_vid = summarize_info({
            'title': 'long', 'duration': 3600,
            'formats': [{'height': 1080, 'vcodec': 'avc1', 'acodec': 'mp4a'}],
        })
        self.assertTrue(long_vid['gif_ok'])
        self.assertFalse(long_vid['native_gif'])
        self.assertIsNone(long_vid['gif_kind'])
        self.assertFalse(long_vid['audio_only'])

        # Audio-only cannot make a GIF
        audio_only = summarize_info({
            'title': 'song', 'duration': 180,
            'formats': [{'vcodec': 'none', 'acodec': 'mp4a', 'ext': 'm4a'}],
        })
        self.assertFalse(audio_only['gif_ok'])
        self.assertFalse(audio_only['native_gif'])
        self.assertIsNone(audio_only['gif_kind'])
        self.assertTrue(audio_only['audio_only'])

        # X animated_gif post (tweet_video URL, duration None, no audio formats)
        x_gif = summarize_info({
            'title': 'funny gif', 'duration': None, 'extractor_key': 'Twitter',
            'formats': [{'format_id': 'http', 'url': 'https://video.twimg.com/tweet_video/abc123.mp4',
                         'ext': 'mp4', 'vcodec': None, 'acodec': None}],
        }, site='x')
        self.assertTrue(x_gif['gif_ok'])
        self.assertTrue(x_gif['native_gif'])
        self.assertEqual(x_gif['gif_kind'], 'x')

        # Fallback: site x and no audio formats at all
        x_gif_fallback = summarize_info({
            'title': 'silent clip', 'duration': 4.0,
            'formats': [{'height': 360, 'vcodec': 'avc1', 'acodec': 'none'}],
        }, site='x')
        self.assertTrue(x_gif_fallback['gif_ok'])
        self.assertTrue(x_gif_fallback['native_gif'])
        self.assertEqual(x_gif_fallback['gif_kind'], 'x')

        # Normal X video with audio formats is NOT native_gif
        x_video = summarize_info({
            'title': 'x vid', 'duration': 45.0, 'extractor_key': 'Twitter',
            'formats': [
                {'format_id': 'hls-audio-128000', 'vcodec': 'none', 'acodec': 'mp4a.40.2', 'ext': 'mp4'},
                {'format_id': 'http-832', 'url': 'https://video.twimg.com/ext_tw_video/1/pu/vid/720x1280/a.mp4',
                 'height': 720, 'vcodec': None, 'acodec': None},
            ],
        }, site='x')
        self.assertTrue(x_video['gif_ok'])
        self.assertFalse(x_video['native_gif'])
        self.assertIsNone(x_video['gif_kind'])

        # Twitter Spaces (audio only on X) is NOT native_gif and NOT gif_ok
        x_space = summarize_info({
            'title': 'space', 'duration': 600, 'extractor': 'twitter:spaces',
            'formats': [{'vcodec': 'none', 'acodec': 'aac', 'ext': 'm4a'}],
        }, site='x')
        self.assertFalse(x_space['gif_ok'])
        self.assertFalse(x_space['native_gif'])
        self.assertIsNone(x_space['gif_kind'])

    def test_thumbnail_upgraded_to_https(self):
        s = summarize_info({'thumbnail': 'http://i0.hdslb.com/bfs/archive/a.jpg', 'formats': []})
        self.assertEqual(s['thumbnail'], 'https://i0.hdslb.com/bfs/archive/a.jpg')
        self.assertFalse(s['gif_ok'])
        self.assertFalse(s['native_gif'])
        self.assertIsNone(s['gif_kind'])

    def test_format_options(self):
        self.assertEqual(format_options('video', '720', True)['format_sort'][:2], ['res:720', 'vcodec:h264'])
        self.assertEqual(format_options('video', 'best', True)['merge_output_format'], 'mp4')
        self.assertEqual(format_options('video', '720', False)['format'], 'b')  # no ffmpeg → no merging
        self.assertEqual(format_options('audio', 'best', True)['format'], 'ba[ext=m4a]/ba/b')
        self.assertEqual(format_options('gif', 'best', True)['format_sort'], ['vcodec:h264', 'res:720'])

    def test_gif_command_size_without_duration_cap(self):
        cmd = gif_command('ffmpeg', 'in.mp4', 'out.gif', fps=10, size=320)
        self.assertNotIn('-t', cmd)
        self.assertNotIn('-ss', cmd)
        vf = cmd[cmd.index('-vf') + 1]
        self.assertIn('fps=10', vf)
        self.assertIn('min(320,iw)', vf)  # longest side capped, never upscaled
        self.assertIn('min(320,ih)', vf)
        self.assertIn('force_original_aspect_ratio=decrease', vf)
        self.assertEqual(cmd[-1], 'out.gif')

    def test_gif_command_with_range(self):
        cmd = gif_command('ffmpeg', 'in.mp4', 'out.gif', fps=15, size=480, start=12, end=40)
        i_idx = cmd.index('-i')
        ss_idx = cmd.index('-ss')
        t_idx = cmd.index('-t')
        self.assertLess(ss_idx, i_idx)
        self.assertLess(t_idx, i_idx)
        self.assertEqual(cmd[ss_idx + 1], '12')
        self.assertEqual(cmd[t_idx + 1], '28')

        cmd_from_zero = gif_command('ffmpeg', 'in.mp4', 'out.gif', start=0, end=15.5)
        self.assertNotIn('-ss', cmd_from_zero)
        self.assertEqual(cmd_from_zero[cmd_from_zero.index('-t') + 1], '15.5')

        cmd_to_end = gif_command('ffmpeg', 'in.mp4', 'out.gif', start=7.25, end=None)
        self.assertEqual(cmd_to_end[cmd_to_end.index('-ss') + 1], '7.25')
        self.assertNotIn('-t', cmd_to_end)

        with self.assertRaises(ValueError):
            gif_command('ffmpeg', 'in.mp4', 'out.gif', start=20, end=10)

    def test_pick(self):
        self.assertEqual(_pick('15', (10, 15), 10), 15)
        self.assertEqual(_pick(99, (10, 15), 10), 10)
        self.assertEqual(_pick('x', (10, 15), 10), 10)


class EngineTests(unittest.TestCase):
    def _engine(self, d, ffmpeg):
        e = Engine(d)
        self.assertTrue(e.ffmpeg_ready.wait(5))
        e.ffmpeg = ffmpeg
        return e

    def test_status_reports_gif_warn_seconds(self):
        with tempfile.TemporaryDirectory() as d:
            e = Engine(d)
            st = e.status()
            self.assertEqual(st['gif_warn_seconds'], 30)
            self.assertNotIn('gif_max_seconds', st)

    def test_file_path_rejects_traversal(self):
        with tempfile.TemporaryDirectory() as d:
            e = Engine(d)
            (Path(d) / 'a.mp4').write_bytes(b'x')
            self.assertIsNotNone(e.file_path('a.mp4'))
            self.assertIsNone(e.file_path('../a.mp4'))
            self.assertIsNone(e.file_path('/etc/passwd'))
            self.assertIsNone(e.file_path('missing.mp4'))

    def test_start_validates_and_clamps_range(self):
        with tempfile.TemporaryDirectory() as d:
            e = self._engine(d, 'ffmpeg')
            e._run = lambda job: None
            with self.assertRaises(ValueError):
                e.start({'url': 'not a link'})
            with self.assertRaises(ValueError):
                e.start({'url': 'https://x.com/a/status/1', 'mode': 'nope'})
            with self.assertRaises(ValueError):
                e.start({'url': 'https://youtu.be/abc', 'mode': 'gif', 'start': 20, 'end': 10})

            j1 = e.start({'url': 'https://youtu.be/abc', 'mode': 'gif', 'start': -4, 'end': 25})
            self.assertEqual(j1['start'], 0.0)
            self.assertEqual(j1['end'], 25.0)

            j2 = e.start({'url': 'https://youtu.be/abc', 'mode': 'gif', 'start': 'bad', 'end': '15'})
            self.assertIsNone(j2['start'])
            self.assertEqual(j2['end'], 15.0)

    def test_direct_gif_allowed_without_ffmpeg_and_ignores_range(self):
        with tempfile.TemporaryDirectory() as d:
            e = self._engine(d, None)
            e._run = lambda job: None
            with self.assertRaises(ValueError):
                e.start({'url': 'https://youtu.be/abc', 'mode': 'gif'})
            job = e.start({'url': 'https://example.com/funny.gif?v=1', 'mode': 'gif', 'start': 5, 'end': 10})
            self.assertIsNone(job['start'])
            self.assertIsNone(job['end'])

    def test_probe_and_download_direct_gif(self):
        gif_bytes = b'GIF89a\x01\x00\x01\x00\x80\x00\x00\xff\xff\xff\x00\x00\x00!\xf9\x04\x01\x00\x00\x00\x00,\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02D\x01\x00;'

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_HEAD(self):
                if self.path.startswith('/by-header'):
                    self.send_response(405)
                    self.end_headers()
                    return
                self.send_response(200)
                self.send_header('Content-Type', 'image/gif')
                self.send_header('Content-Length', str(len(gif_bytes)))
                self.end_headers()

            def do_GET(self):
                self.send_response(200)
                self.send_header('Content-Type', 'image/gif')
                self.send_header('Content-Length', str(len(gif_bytes)))
                if self.path.startswith('/by-header'):
                    self.send_header('Content-Disposition', 'attachment; filename="my:bad*cat.gif"')
                self.end_headers()
                self.wfile.write(gif_bytes)

        server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        base = f'http://127.0.0.1:{server.server_port}'
        try:
            with tempfile.TemporaryDirectory() as d:
                e = self._engine(d, None)

                p1 = e.probe(f'{base}/Rotating_earth_%28large%29.gif?foo=bar')
                self.assertEqual(p1['site'], 'other')
                self.assertEqual(p1['items'], [{
                    'title': 'Rotating_earth_(large)',
                    'uploader': '',
                    'duration': None,
                    'thumbnail': f'{base}/Rotating_earth_%28large%29.gif?foo=bar',
                    'heights': [],
                    'vertical': False,
                    'gif_ok': True,
                    'native_gif': True,
                    'gif_kind': 'file',
                    'audio_only': False,
                }])

                p2 = e.probe(f'{base}/by-header')
                self.assertEqual(p2['items'][0]['gif_kind'], 'file')
                self.assertTrue(p2['items'][0]['native_gif'])
                self.assertTrue(p2['items'][0]['gif_ok'])
                self.assertEqual(p2['items'][0]['title'], 'my:bad*cat')

                j1 = e.start({'url': p1['url'], 'mode': 'gif', 'title': p1['items'][0]['title']})
                j2 = e.start({'url': p1['url'], 'mode': 'gif', 'title': p1['items'][0]['title']})
                j3 = e.start({'url': p2['url'], 'mode': 'gif', 'title': p2['items'][0]['title']})
                for _ in range(100):
                    jobs = {j['id']: j for j in e.list_jobs()}
                    if all(jobs[jid]['status'] == 'done' for jid in (j1['id'], j2['id'], j3['id'])):
                        break
                    time.sleep(0.03)
                jobs = {j['id']: j for j in e.list_jobs()}
                self.assertEqual(jobs[j1['id']]['status'], 'done')
                self.assertEqual(jobs[j2['id']]['status'], 'done')
                self.assertEqual(jobs[j3['id']]['status'], 'done')
                self.assertEqual({jobs[j1['id']]['files'][0], jobs[j2['id']]['files'][0]},
                                 {'Rotating_earth_(large).gif', 'Rotating_earth_(large) (1).gif'})
                self.assertEqual(jobs[j3['id']]['files'], ['my_bad_cat.gif'])
                for fname in (jobs[j1['id']]['files'][0], jobs[j2['id']]['files'][0], 'my_bad_cat.gif'):
                    self.assertEqual((Path(d) / fname).read_bytes(), gif_bytes)
                self.assertEqual([p.name for p in Path(d).glob('.partial-*')], [])
        finally:
            server.shutdown()
            server.server_close()

    def test_to_gif_uses_range_and_span_progress(self):
        with tempfile.TemporaryDirectory() as d:
            e = self._engine(d, 'ffmpeg')
            src = Path(d) / 'clip [id].mp4'
            src.write_bytes(b'video')
            from pullclip.downloader import Job
            job = Job(url='https://youtu.be/id', mode='gif', quality='best', item=0, fps=15, width=480,
                      cookies_browser=None, title='clip', thumbnail=None, start=10.0, end=30.0)
            job.duration = 120.0
            job.files = [src.name]

            seen_cmd = []

            class FakeProc:
                def __init__(self, cmd, **kwargs):
                    seen_cmd.extend(cmd)
                    Path(cmd[-1]).write_bytes(b'GIF89a')
                    self.stdout = io.StringIO('out_time_us=10000000\nprogress=end\n')
                    self.stderr = io.StringIO('')
                    self.returncode = 0

                def __enter__(self):
                    return self

                def __exit__(self, *args):
                    return False

            with mock.patch('pullclip.downloader.subprocess.Popen', side_effect=FakeProc):
                e._to_gif(job)

            self.assertEqual(seen_cmd[seen_cmd.index('-ss') + 1], '10')
            self.assertEqual(seen_cmd[seen_cmd.index('-t') + 1], '20')
            self.assertEqual(round(job.progress, 1), 50.0)  # 10s / 20-second span = 50%
            self.assertFalse(src.exists())
            self.assertEqual(job.files, ['clip [id].gif'])
            self.assertTrue((Path(d) / 'clip [id].gif').is_file())

    def test_direct_gif_cancel_cleans_partial(self):
        first_chunk_sent = threading.Event()
        allow_finish = threading.Event()

        class SlowHandler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                self.send_response(200)
                self.send_header('Content-Type', 'image/gif')
                self.send_header('Content-Length', '1000')
                self.end_headers()
                self.wfile.write(b'GIF89a')
                self.wfile.flush()
                first_chunk_sent.set()
                allow_finish.wait(2)
                try:
                    self.wfile.write(b'\x00' * 100)
                except OSError:
                    pass

        server = ThreadingHTTPServer(('127.0.0.1', 0), SlowHandler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            with tempfile.TemporaryDirectory() as d:
                e = self._engine(d, None)
                job = e.start({'url': f'http://127.0.0.1:{server.server_port}/slow.gif', 'mode': 'gif'})
                self.assertTrue(first_chunk_sent.wait(3))
                e.cancel(job['id'])
                allow_finish.set()
                for _ in range(100):
                    cur = {j['id']: j for j in e.list_jobs()}[job['id']]
                    if cur['status'] == 'cancelled':
                        break
                    time.sleep(0.03)
                cur = {j['id']: j for j in e.list_jobs()}[job['id']]
                self.assertEqual(cur['status'], 'cancelled')
                self.assertFalse((Path(d) / 'slow.gif').exists())
                self.assertEqual([p.name for p in Path(d).glob('.partial-*')], [])
        finally:
            allow_finish.set()
            server.shutdown()
            server.server_close()

    def test_retry_preserves_range_and_download_clamps_end(self):
        with tempfile.TemporaryDirectory() as d:
            e = self._engine(d, 'ffmpeg')
            e._run = lambda job: None
            j = e.start({'url': 'https://youtu.be/abc', 'mode': 'gif', 'start': 12, 'end': 90})
            self.assertEqual(j['start'], 12.0)
            self.assertEqual(j['end'], 90.0)
            retried = e.start({**j})
            self.assertEqual(retried['start'], 12.0)
            self.assertEqual(retried['end'], 90.0)

            vid = Path(d) / 'v [abc].mp4'
            vid.write_bytes(b'x')
            job_obj = e.jobs[retried['id']]

            class FakeYDL:
                def __init__(self, opts):
                    self.opts = opts

                def __enter__(self):
                    return self

                def __exit__(self, *args):
                    return False

                def extract_info(self, url, download=True):
                    self.assertNotIn('match_filter', self.opts)
                    return {
                        'title': 'v',
                        'duration': 45.0,
                        'requested_downloads': [{'filepath': str(vid)}],
                    }

            FakeYDL.assertNotIn = self.assertNotIn
            with mock.patch('pullclip.downloader.yt_dlp.YoutubeDL', side_effect=FakeYDL):
                e._download(job_obj)
            self.assertEqual(job_obj.start, 12.0)
            self.assertEqual(job_obj.end, 45.0)

    def test_probe_non_gif_falls_back_to_ytdlp(self):
        class HtmlHandler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_HEAD(self):
                self.send_response(200)
                self.send_header('Content-Type', 'text/html')
                self.end_headers()

        server = ThreadingHTTPServer(('127.0.0.1', 0), HtmlHandler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            with tempfile.TemporaryDirectory() as d:
                e = Engine(d)
                fake_info = {
                    'title': 'Some Video',
                    'duration': 95.0,
                    'formats': [{'height': 720, 'vcodec': 'avc1', 'acodec': 'mp4a'}],
                }
                with mock.patch('pullclip.downloader.yt_dlp.YoutubeDL') as ydl_cls:
                    ydl_cls.return_value.__enter__.return_value.extract_info.return_value = fake_info
                    ydl_cls.sanitize_info.return_value = fake_info
                    res = e.probe(f'http://127.0.0.1:{server.server_port}/watch')
                self.assertEqual(res['site'], 'other')
                self.assertEqual(res['items'][0]['title'], 'Some Video')
                self.assertTrue(res['items'][0]['gif_ok'])
                self.assertFalse(res['items'][0]['native_gif'])
                self.assertIsNone(res['items'][0]['gif_kind'])
        finally:
            server.shutdown()
            server.server_close()


if __name__ == '__main__':
    unittest.main()
