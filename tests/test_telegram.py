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

from pullclip.downloader import Engine
from pullclip.telegram import is_telegram_host, parse_telegram_embed, parse_telegram_url


class TelegramUrlTests(unittest.TestCase):
    def test_is_telegram_host(self):
        for h in ('t.me', 'www.t.me', 'telegram.me', 'm.telegram.me', 'telegram.dog'):
            self.assertTrue(is_telegram_host(h))
        for h in ('youtube.com', 't.co', 'nott.me', ''):
            self.assertFalse(is_telegram_host(h))

    def test_parse_valid_urls(self):
        p1 = parse_telegram_url('https://t.me/europa_press/613')
        self.assertEqual(p1['channel'], 'europa_press')
        self.assertEqual(p1['msg_id'], '613')
        self.assertEqual(p1['canonical_url'], 'https://t.me/europa_press/613')
        self.assertEqual(p1['embed_url'], 'https://t.me/europa_press/613?embed=1')
        self.assertFalse(p1['single'])

        p2 = parse_telegram_url('https://t.me/s/durov/551')
        self.assertEqual(p2['canonical_url'], 'https://t.me/durov/551')
        self.assertEqual(p2['embed_url'], 'https://t.me/durov/551?embed=1')

        p3 = parse_telegram_url('https://telegram.me/vorposte/29342?single')
        self.assertEqual(p3['canonical_url'], 'https://t.me/vorposte/29342?single')
        self.assertTrue(p3['single'])

        p4 = parse_telegram_url('https://telegram.dog/mygroup/42/999?comment=1')
        self.assertEqual(p4['channel'], 'mygroup')
        self.assertEqual(p4['msg_id'], '999')
        self.assertEqual(p4['canonical_url'], 'https://t.me/mygroup/999')

    def test_rejects_private_channel_and_bad_urls(self):
        for private_url in (
            'https://t.me/c/123456789/10',
            'https://t.me/+AbCdEfGhIjK',
            'https://t.me/joinchat/AbCdEfGhIjK',
            'https://t.me/addlist/abc123',
        ):
            with self.assertRaisesRegex(ValueError, 'Private Telegram'):
                parse_telegram_url(private_url)

        for chan_url in ('https://t.me/durov', 'https://t.me/s/durov'):
            with self.assertRaisesRegex(ValueError, 'specific post'):
                parse_telegram_url(chan_url)

        for bad_url in ('https://t.me/', 'https://t.me/ab/12', 'https://t.me/durov/abc', 'https://example.com/durov/1'):
            with self.assertRaises(ValueError):
                parse_telegram_url(bad_url)


class TelegramEmbedTests(unittest.TestCase):
    def test_standard_video_and_dimensions(self):
        html = """
        <div class="tgme_widget_message">
          <div class="tgme_widget_message_author">
            <a class="tgme_widget_message_owner_name" href="https://t.me/europa_press"><span>Europa Press</span></a>
            <a class="tgme_widget_message_owner_name"><i class="verified-icon">✔</i></a>
          </div>
          <a class="tgme_widget_message_reply" href="https://t.me/europa_press/600">
            <div class="tgme_widget_message_text">Quoted reply text</div>
          </a>
          <a class="tgme_widget_message_video_player" href="https://t.me/europa_press/613">
            <i class="tgme_widget_message_video_thumb" style="background-image:url('http://cdn4.telesco.pe/file/thumb.jpg')"></i>
            <div class="tgme_widget_message_video_wrap" style="width:848px;padding-top:56.60377%">
              <video src="https://cdn4.telesco.pe/file/vid.mp4?token=a&amp;b=1" class="tgme_widget_message_video"></video>
            </div>
            <div class="message_video_play"></div>
            <time class="message_video_duration">1:01</time>
          </a>
          <div class="tgme_widget_message_text">Lava flow<br/>updates</div>
        </div>
        """
        items = parse_telegram_embed(html, 'europa_press', '613')
        self.assertEqual(len(items), 1)
        it = items[0]
        self.assertEqual(it['id'], '613')
        self.assertEqual(it['title'], 'Lava flow updates')
        self.assertEqual(it['uploader'], 'Europa Press')
        self.assertEqual(it['duration'], 61.0)
        self.assertEqual(it['thumbnail'], 'https://cdn4.telesco.pe/file/thumb.jpg')
        self.assertEqual(it['media_url'], 'https://cdn4.telesco.pe/file/vid.mp4?token=a&b=1')
        self.assertEqual(it['heights'], [480])
        self.assertFalse(it['vertical'])
        self.assertTrue(it['gif_ok'])
        self.assertFalse(it['native_gif'])
        self.assertIsNone(it['gif_kind'])
        self.assertFalse(it['audio_only'])

    def test_blurred_vertical_video_picks_main_video_not_gif(self):
        html = """
        <div class="tgme_widget_message_author"><a class="tgme_widget_message_owner_name">Prank</a></div>
        <a class="tgme_widget_message_video_player blured" href="https://t.me/prank/6699">
          <i class="tgme_widget_message_video_thumb" style="background-image:url('https://cdn1.telesco.pe/t.jpg')"></i>
          <video src="https://cdn1.telesco.pe/blur.mp4" class="tgme_widget_message_video blured js-message_video_blured" muted></video>
          <div class="tgme_widget_message_video_wrap" style="width:720px;padding-top:133.3333%">
            <video src="https://cdn1.telesco.pe/real.mp4" class="tgme_widget_message_video js-message_video"></video>
          </div>
          <div class="message_video_play"></div>
          <time class="message_video_duration">0:24</time>
        </a>
        """
        items = parse_telegram_embed(html, 'prank', '6699')
        self.assertEqual(len(items), 1)
        it = items[0]
        self.assertEqual(it['media_url'], 'https://cdn1.telesco.pe/real.mp4')
        self.assertEqual(it['heights'], [720])
        self.assertTrue(it['vertical'])
        self.assertFalse(it['native_gif'])
        self.assertIsNone(it['gif_kind'])
        self.assertEqual(it['duration'], 24.0)

    def test_telegram_gif_detected_as_native_gif(self):
        html = """
        <div class="tgme_widget_message_author"><a class="tgme_widget_message_owner_name">Pavel Durov</a></div>
        <a class="tgme_widget_message_video_player" href="https://t.me/durov/551">
          <i class="tgme_widget_message_video_thumb" style="background-image:url('https://cdn4.telesco.pe/g.jpg')"></i>
          <div class="tgme_widget_message_video_wrap" style="width:1920px;padding-top:100%">
            <video src="https://cdn4.telesco.pe/anim.mp4" class="tgme_widget_message_video" preload muted autoplay loop playsinline></video>
          </div>
        </a>
        <div class="tgme_widget_message_text">Birthday GIF</div>
        """
        items = parse_telegram_embed(html, 'durov', '551')
        self.assertEqual(len(items), 1)
        it = items[0]
        self.assertEqual(it['media_type'], 'gif')
        self.assertTrue(it['gif_ok'])
        self.assertTrue(it['native_gif'])
        self.assertEqual(it['gif_kind'], 'telegram')
        self.assertFalse(it['audio_only'])
        self.assertIsNone(it['duration'])
        self.assertEqual(it['heights'], [1920])

    def test_round_video_and_voice_and_album_single(self):
        html = """
        <div class="tgme_widget_message_author"><a class="tgme_widget_message_owner_name">Updates</a></div>
        <a class="tgme_widget_message_roundvideo_player" href="https://t.me/updates/10">
          <i class="tgme_widget_message_roundvideo_thumb" style="background-image:url('https://cdn.telesco.pe/rv.jpg')"></i>
          <video src="https://cdn.telesco.pe/round.mp4" playsinline></video>
          <time class="tgme_widget_message_roundvideo_duration">0:15</time>
        </a>
        <a class="tgme_widget_message_voice_player" href="https://t.me/updates/11">
          <audio src="https://cdn.telesco.pe/voice.ogg"></audio>
          <time class="tgme_widget_message_voice_duration">0:09</time>
        </a>
        <a class="tgme_widget_message_video_player" href="https://t.me/updates/12">
          <video src="https://cdn.telesco.pe/gif.mp4" muted autoplay loop></video>
        </a>
        """
        items = parse_telegram_embed(html, 'updates', '10', single=False)
        self.assertEqual([x['media_type'] for x in items], ['roundvideo', 'voice', 'gif'])
        self.assertTrue(items[0]['gif_ok'])
        self.assertFalse(items[0]['audio_only'])
        self.assertEqual(items[0]['duration'], 15.0)
        self.assertTrue(items[1]['audio_only'])
        self.assertFalse(items[1]['gif_ok'])
        self.assertEqual(items[1]['ext'], 'ogg')
        self.assertEqual(items[1]['duration'], 9.0)
        self.assertTrue(items[2]['native_gif'])

        single_items = parse_telegram_embed(html, 'updates', '11', single=True)
        self.assertEqual(len(single_items), 1)
        self.assertEqual(single_items[0]['id'], '11')

    def test_error_messages_for_missing_too_big_and_photo_only(self):
        with self.assertRaisesRegex(ValueError, 'not found'):
            parse_telegram_embed('<div class="tgme_widget_message_error">Post not found</div>', 'durov', '999')

        too_big_html = """
        <a class="tgme_widget_message_video_player" href="https://t.me/durov/77">
          <div class="message_media_not_supported_label">Media is too big</div>
        </a>
        """
        with self.assertRaisesRegex(ValueError, '20 MB'):
            parse_telegram_embed(too_big_html, 'durov', '77')

        with self.assertRaisesRegex(ValueError, 'No video, GIF, or audio'):
            parse_telegram_embed('<div class="tgme_widget_message_photo"></div>', 'durov', '12')


class TelegramEngineTests(unittest.TestCase):
    def _engine(self, d, ffmpeg='ffmpeg'):
        e = Engine(d)
        self.assertTrue(e.ffmpeg_ready.wait(5))
        e.ffmpeg = ffmpeg
        return e

    def _wait_job(self, engine, job_id, timeout=3.0):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            cur = {j['id']: j for j in engine.list_jobs()}[job_id]
            if cur['status'] in ('done', 'error', 'cancelled'):
                return cur
            time.sleep(0.02)
        self.fail(f'Job {job_id} did not finish')

    def test_probe_and_downloads_via_local_http(self):
        mp4_bytes = b'\x00\x00\x00\x18ftypmp42' + b'\x00' * 128
        ogg_bytes = b'OggS' + b'\x00' * 128

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                if self.path == '/video.mp4':
                    body, ctype = mp4_bytes, 'video/mp4'
                elif self.path == '/voice.ogg':
                    body, ctype = ogg_bytes, 'audio/ogg'
                else:
                    self.send_response(404)
                    self.end_headers()
                    return
                self.send_response(200)
                self.send_header('Content-Type', ctype)
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        server = ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        base = f'http://127.0.0.1:{server.server_port}'
        try:
            def fake_fetch(url, **kwargs):
                parsed = parse_telegram_url(url)
                items = [
                    {
                        'id': '101', 'media_url': f'{base}/video.mp4', 'media_type': 'video', 'ext': 'mp4',
                        'title': 'Clip One', 'uploader': 'Channel', 'duration': 42.0,
                        'thumbnail': 'https://cdn.telesco.pe/t.jpg', 'heights': [720], 'vertical': False,
                        'gif_ok': True, 'native_gif': False, 'gif_kind': None, 'audio_only': False,
                    },
                    {
                        'id': '102', 'media_url': f'{base}/voice.ogg', 'media_type': 'voice', 'ext': 'ogg',
                        'title': 'Voice Note', 'uploader': 'Channel', 'duration': 9.0,
                        'thumbnail': None, 'heights': [], 'vertical': False,
                        'gif_ok': False, 'native_gif': False, 'gif_kind': None, 'audio_only': True,
                    },
                ]
                return parsed, items

            with tempfile.TemporaryDirectory() as d, mock.patch('pullclip.downloader.fetch_telegram_post', side_effect=fake_fetch):
                e = self._engine(d, ffmpeg='ffmpeg')

                # Probe normalizes t.me/s/... and omits internal media_url
                probed = e.probe('https://t.me/s/demo_chan/101')
                self.assertEqual(probed['url'], 'https://t.me/demo_chan/101')
                self.assertEqual(probed['site'], 'telegram')
                self.assertEqual(len(probed['items']), 2)
                self.assertNotIn('media_url', probed['items'][0])
                self.assertFalse(probed['items'][0]['audio_only'])
                self.assertTrue(probed['items'][1]['audio_only'])

                # Video download
                j_vid = e.start({'url': probed['url'], 'mode': 'video', 'item': 0})
                r_vid = self._wait_job(e, j_vid['id'])
                self.assertEqual(r_vid['status'], 'done')
                self.assertEqual(r_vid['files'], ['Clip One [tg-demo_chan-101].mp4'])
                self.assertEqual((Path(d) / r_vid['files'][0]).read_bytes(), mp4_bytes)

                # GIF download with range (mock ffmpeg)
                seen_gif_cmds = []

                class FakeGifProc:
                    def __init__(self, cmd, **kwargs):
                        seen_gif_cmds.append(cmd)
                        Path(cmd[-1]).write_bytes(b'GIF89a')
                        self.stdout = io.StringIO('out_time_us=5000000\nprogress=end\n')
                        self.stderr = io.StringIO('')
                        self.returncode = 0

                    def __enter__(self):
                        return self

                    def __exit__(self, *args):
                        return False

                with mock.patch('pullclip.downloader.subprocess.Popen', side_effect=FakeGifProc):
                    j_gif = e.start({'url': probed['url'], 'mode': 'gif', 'item': 0, 'start': 5, 'end': 15})
                    r_gif = self._wait_job(e, j_gif['id'])
                self.assertEqual(r_gif['status'], 'done')
                self.assertEqual(r_gif['files'], ['Clip One [tg-demo_chan-101].gif'])
                self.assertIn('-ss', seen_gif_cmds[0])
                self.assertEqual(seen_gif_cmds[0][seen_gif_cmds[0].index('-t') + 1], '10')

                # Audio extraction from video -> .m4a via mocked ffmpeg
                class FakeAudioProc:
                    def __init__(self, cmd, **kwargs):
                        Path(cmd[-1]).write_bytes(b'M4A')
                        self.stdout = io.StringIO('out_time_us=42000000\nprogress=end\n')
                        self.stderr = io.StringIO('')
                        self.returncode = 0

                    def __enter__(self):
                        return self

                    def __exit__(self, *args):
                        return False

                with mock.patch('pullclip.downloader.subprocess.Popen', side_effect=FakeAudioProc):
                    j_aud = e.start({'url': probed['url'], 'mode': 'audio', 'item': 0})
                    r_aud = self._wait_job(e, j_aud['id'])
                self.assertEqual(r_aud['status'], 'done')
                self.assertEqual(r_aud['files'], ['Clip One [tg-demo_chan-101].m4a'])

                # Muted GIF audio extraction error surfaced cleanly
                class FakeNoAudioProc:
                    def __init__(self, cmd, **kwargs):
                        self.stdout = io.StringIO('')
                        self.stderr = io.StringIO('Output file does not contain any stream\n')
                        self.returncode = 1

                    def __enter__(self):
                        return self

                    def __exit__(self, *args):
                        return False

                with mock.patch('pullclip.downloader.subprocess.Popen', side_effect=FakeNoAudioProc):
                    j_mute = e.start({'url': probed['url'], 'mode': 'audio', 'item': 0})
                    r_mute = self._wait_job(e, j_mute['id'])
                self.assertEqual(r_mute['status'], 'error')
                self.assertIn('no audio track', r_mute['error'])

                # Voice message rejected in video mode
                j_bad = e.start({'url': probed['url'], 'mode': 'video', 'item': 1})
                r_bad = self._wait_job(e, j_bad['id'])
                self.assertEqual(r_bad['status'], 'error')
                self.assertIn('voice message', r_bad['error'])

                # Voice message saved as .ogg when ffmpeg is absent
                e.ffmpeg = None
                j_ogg = e.start({'url': probed['url'], 'mode': 'audio', 'item': 1})
                r_ogg = self._wait_job(e, j_ogg['id'])
                self.assertEqual(r_ogg['status'], 'done')
                self.assertEqual(r_ogg['files'], ['Voice Note [tg-demo_chan-102].ogg'])
                self.assertEqual((Path(d) / r_ogg['files'][0]).read_bytes(), ogg_bytes)
                self.assertEqual([p.name for p in Path(d).glob('.partial-*')], [])
        finally:
            server.shutdown()
            server.server_close()

    def test_telegram_cancel_cleans_partial(self):
        first_chunk = threading.Event()
        release = threading.Event()

        class SlowHandler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                self.send_response(200)
                self.send_header('Content-Type', 'video/mp4')
                self.send_header('Content-Length', '1000')
                self.end_headers()
                self.wfile.write(b'\x00' * 16)
                self.wfile.flush()
                first_chunk.set()
                release.wait(2)
                try:
                    self.wfile.write(b'\x00' * 32)
                except OSError:
                    pass

        server = ThreadingHTTPServer(('127.0.0.1', 0), SlowHandler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        base = f'http://127.0.0.1:{server.server_port}'
        try:
            def fake_fetch(url, **kwargs):
                return parse_telegram_url(url), [{
                    'id': '5', 'media_url': f'{base}/slow.mp4', 'media_type': 'video', 'ext': 'mp4',
                    'title': 'Slow', 'uploader': 'Chan', 'duration': 10.0, 'thumbnail': None,
                    'heights': [480], 'vertical': False, 'gif_ok': True, 'native_gif': False,
                    'gif_kind': None, 'audio_only': False,
                }]

            with tempfile.TemporaryDirectory() as d, mock.patch('pullclip.downloader.fetch_telegram_post', side_effect=fake_fetch):
                e = self._engine(d, ffmpeg=None)
                job = e.start({'url': 'https://t.me/chan/5', 'mode': 'video'})
                self.assertTrue(first_chunk.wait(3))
                e.cancel(job['id'])
                release.set()
                res = self._wait_job(e, job['id'])
                self.assertEqual(res['status'], 'cancelled')
                self.assertEqual([p.name for p in Path(d).glob('.partial-*')], [])
        finally:
            release.set()
            server.shutdown()
            server.server_close()


if __name__ == '__main__':
    unittest.main()
