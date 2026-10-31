import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / 'src'))

from pullclip.downloader import (Engine, _pick, classify_site, extract_url, format_options, gif_command,
                                 gif_eligible, summarize_info)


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
        self.assertEqual(classify_site('https://vimeo.com/1'), 'other')

    def test_gif_eligible(self):
        self.assertTrue(gif_eligible(3.2))
        self.assertTrue(gif_eligible(20))
        self.assertTrue(gif_eligible(20.02))  # X rounding
        self.assertFalse(gif_eligible(21))
        self.assertFalse(gif_eligible(None))
        self.assertFalse(gif_eligible(0))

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

    def test_thumbnail_upgraded_to_https(self):
        s = summarize_info({'thumbnail': 'http://i0.hdslb.com/bfs/archive/a.jpg', 'formats': []})
        self.assertEqual(s['thumbnail'], 'https://i0.hdslb.com/bfs/archive/a.jpg')

    def test_format_options(self):
        self.assertEqual(format_options('video', '720', True)['format_sort'][:2], ['res:720', 'vcodec:h264'])
        self.assertEqual(format_options('video', 'best', True)['merge_output_format'], 'mp4')
        self.assertEqual(format_options('video', '720', False)['format'], 'b')  # no ffmpeg → no merging
        self.assertEqual(format_options('audio', 'best', True)['format'], 'ba[ext=m4a]/ba/b')
        self.assertEqual(format_options('gif', 'best', True)['format_sort'], ['vcodec:h264', 'res:720'])

    def test_gif_command_caps_length_and_size(self):
        cmd = gif_command('ffmpeg', 'in.mp4', 'out.gif', fps=10, size=320)
        self.assertEqual(cmd[cmd.index('-t') + 1], '21')
        vf = cmd[cmd.index('-vf') + 1]
        self.assertIn('fps=10', vf)
        self.assertIn("min(320,iw)", vf)  # longest side capped, never upscaled
        self.assertIn("min(320,ih)", vf)
        self.assertIn('force_original_aspect_ratio=decrease', vf)
        self.assertEqual(cmd[-1], 'out.gif')

    def test_pick(self):
        self.assertEqual(_pick('15', (10, 15), 10), 15)
        self.assertEqual(_pick(99, (10, 15), 10), 10)
        self.assertEqual(_pick('x', (10, 15), 10), 10)


class EngineFiles(unittest.TestCase):
    def test_file_path_rejects_traversal(self):
        with tempfile.TemporaryDirectory() as d:
            e = Engine(d)
            (Path(d) / 'a.mp4').write_bytes(b'x')
            self.assertIsNotNone(e.file_path('a.mp4'))
            self.assertIsNone(e.file_path('../a.mp4'))
            self.assertIsNone(e.file_path('/etc/passwd'))
            self.assertIsNone(e.file_path('missing.mp4'))

    def test_start_validates(self):
        with tempfile.TemporaryDirectory() as d:
            e = Engine(d)
            with self.assertRaises(ValueError):
                e.start({'url': 'not a link'})
            with self.assertRaises(ValueError):
                e.start({'url': 'https://x.com/a/status/1', 'mode': 'nope'})


if __name__ == '__main__':
    unittest.main()
