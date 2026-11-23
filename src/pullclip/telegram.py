"""Fetch and parse public Telegram post links (t.me / telegram.me / telegram.dog)."""

from html.parser import HTMLParser
import re
import urllib.request
from urllib.parse import parse_qs, urlparse

TELEGRAM_HOSTS = frozenset({'t.me', 'telegram.me', 'telegram.dog'})
_USER_RE = re.compile(r'^[A-Za-z][A-Za-z0-9_]{2,}$')
_VOID_TAGS = frozenset({
    'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input',
    'link', 'meta', 'param', 'source', 'track', 'wbr',
})
_THUMB_RE = re.compile(r"background-image\s*:\s*url\((['\"]?)(https?://[^)'\"]+)\1\)", re.I)
_WIDTH_RE = re.compile(r'width\s*:\s*(\d+)px', re.I)
_PADDING_RE = re.compile(r'padding-top\s*:\s*([\d.]+)%', re.I)


def is_telegram_host(host):
    h = (host or '').lower().split(':')[0]
    h = h.removeprefix('www.').removeprefix('m.').removeprefix('mobile.')
    return h in TELEGRAM_HOSTS


def parse_telegram_url(url):
    """Validate and normalize a public Telegram post URL."""
    parsed = urlparse((url or '').strip())
    if parsed.scheme.lower() not in ('http', 'https') or not is_telegram_host(parsed.hostname):
        raise ValueError('Not a Telegram link.')
    segs = [s for s in parsed.path.split('/') if s]
    if not segs:
        raise ValueError('Unsupported Telegram link — copy a link to a public channel or group post.')

    head = segs[0].lower()
    if head == 'c' or segs[0].startswith('+') or head in ('joinchat', 'addlist'):
        raise ValueError("Private Telegram chats and invite links aren't supported — only public channel/group post links work.")

    if len(segs) >= 2 and head == 's':
        segs = segs[1:]

    if len(segs) == 1:
        if _USER_RE.match(segs[0]):
            raise ValueError("That's a Telegram channel link — copy a link to a specific post (e.g. t.me/channel/123).")
        raise ValueError('Unsupported Telegram link — copy a link to a public channel or group post.')

    channel = segs[0]
    if not _USER_RE.match(channel):
        raise ValueError('Unsupported Telegram link — copy a link to a public channel or group post.')

    if len(segs) == 2 and segs[1].isdigit():
        msg_id = segs[1]
    elif len(segs) == 3 and segs[1].isdigit() and segs[2].isdigit():
        msg_id = segs[2]
    else:
        raise ValueError('Unsupported Telegram link — copy a link to a public channel or group post.')

    qs = parse_qs(parsed.query, keep_blank_values=True)
    single = 'single' in qs
    canonical_url = f'https://t.me/{channel}/{msg_id}' + ('?single' if single else '')
    embed_url = f'https://t.me/{channel}/{msg_id}?embed=1'
    return {
        'channel': channel,
        'msg_id': msg_id,
        'canonical_url': canonical_url,
        'embed_url': embed_url,
        'single': single,
    }


def _parse_duration(text):
    parts = [p.strip() for p in (text or '').strip().split(':') if p.strip()]
    if not parts or len(parts) > 3 or not all(p.isdigit() for p in parts):
        return None
    secs = 0
    for p in parts:
        secs = secs * 60 + int(p)
    return float(secs)


def _collapse_ws(parts):
    return ' '.join(''.join(parts).split())


def _upgrade_https(url):
    if url and url.startswith('http://'):
        return 'https://' + url[7:]
    return url


def _item_id_from_href(href, fallback):
    if href:
        segs = [s for s in urlparse(href).path.split('/') if s]
        if segs and segs[-1].isdigit():
            return segs[-1]
    return fallback


class _EmbedParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.owner_parts = []
        self.author_parts = []
        self.text_parts = []
        self.error_parts = []
        self.players = []
        self.saw_too_big = False

        self._meta_captures = []  # list of (depth_at_start, target_list)
        self._seen_meta = set()
        self._reply_depth = 0
        self._player = None
        self._player_depth = 0
        self._in_duration = False
        self._duration_depth = 0
        self._depth = 0

    def handle_starttag(self, tag, attrs):
        tag = tag.lower()
        is_void = tag in _VOID_TAGS
        if not is_void:
            self._depth += 1

        attr_map = {k.lower(): v for k, v in attrs}
        classes = set((attr_map.get('class') or '').split())

        if tag == 'br':
            for _, buf in self._meta_captures:
                buf.append(' ')

        if not is_void and 'tgme_widget_message_reply' in classes and not self._reply_depth:
            self._reply_depth = self._depth

        # Metadata captures (take the first matching element of each kind outside replies).
        if not is_void and not self._reply_depth:
            if 'tgme_widget_message_owner_name' in classes and 'owner' not in self._seen_meta:
                self._seen_meta.add('owner')
                self._meta_captures.append((self._depth, self.owner_parts))
            if 'tgme_widget_message_author' in classes and 'author' not in self._seen_meta:
                self._seen_meta.add('author')
                self._meta_captures.append((self._depth, self.author_parts))
            if 'tgme_widget_message_text' in classes and 'text' not in self._seen_meta:
                self._seen_meta.add('text')
                self._meta_captures.append((self._depth, self.text_parts))
        if not is_void and 'tgme_widget_message_error' in classes and 'error' not in self._seen_meta:
            self._seen_meta.add('error')
            self._meta_captures.append((self._depth, self.error_parts))

        if self._player is None and not is_void:
            for kind, cls_name in (
                ('video', 'tgme_widget_message_video_player'),
                ('roundvideo', 'tgme_widget_message_roundvideo_player'),
                ('voice', 'tgme_widget_message_voice_player'),
            ):
                if cls_name in classes:
                    self._player = {
                        'kind': kind,
                        'href': attr_map.get('href') or '',
                        'videos': [],
                        'audios': [],
                        'thumb_style': '',
                        'wrap_style': '',
                        'duration_parts': [],
                        'has_play': False,
                        'text_parts': [],
                    }
                    self._player_depth = self._depth
                    break
        elif self._player is not None:
            if tag == 'video':
                self._player['videos'].append(attr_map)
            elif tag == 'audio':
                self._player['audios'].append(attr_map)
            if classes & {'tgme_widget_message_video_thumb', 'tgme_widget_message_roundvideo_thumb'}:
                if not self._player['thumb_style']:
                    self._player['thumb_style'] = attr_map.get('style') or ''
            if 'tgme_widget_message_video_wrap' in classes and not self._player['wrap_style']:
                self._player['wrap_style'] = attr_map.get('style') or ''
            if 'message_video_play' in classes or 'tgme_widget_message_video_play' in classes:
                self._player['has_play'] = True
            if tag == 'time' and any('duration' in c for c in classes) and not is_void:
                self._in_duration = True
                self._duration_depth = self._depth

    def handle_startendtag(self, tag, attrs):
        tag = tag.lower()
        attr_map = {k.lower(): v for k, v in attrs}
        classes = set((attr_map.get('class') or '').split())
        if tag == 'br':
            for _, buf in self._meta_captures:
                buf.append(' ')
        if self._player is not None:
            if tag == 'video':
                self._player['videos'].append(attr_map)
            elif tag == 'audio':
                self._player['audios'].append(attr_map)
            elif tag == 'source' and attr_map.get('src'):
                if self._player['kind'] == 'voice' and self._player['audios'] and not self._player['audios'][-1].get('src'):
                    self._player['audios'][-1]['src'] = attr_map['src']
                elif self._player['videos'] and not self._player['videos'][-1].get('src'):
                    self._player['videos'][-1]['src'] = attr_map['src']
            if classes & {'tgme_widget_message_video_thumb', 'tgme_widget_message_roundvideo_thumb'}:
                if not self._player['thumb_style']:
                    self._player['thumb_style'] = attr_map.get('style') or ''

    def handle_data(self, data):
        for _, buf in self._meta_captures:
            buf.append(data)
        if self._player is not None:
            self._player['text_parts'].append(data)
            if self._in_duration:
                self._player['duration_parts'].append(data)
        if 'media is too big' in data.lower():
            self.saw_too_big = True

    def handle_endtag(self, tag):
        tag = tag.lower()
        if tag in _VOID_TAGS:
            return
        if self._in_duration and self._depth <= self._duration_depth:
            self._in_duration = False
        while self._meta_captures and self._depth <= self._meta_captures[-1][0]:
            self._meta_captures.pop()
        if self._player is not None and self._depth <= self._player_depth:
            self.players.append(self._player)
            self._player = None
        if self._reply_depth and self._depth <= self._reply_depth:
            self._reply_depth = 0
        self._depth = max(0, self._depth - 1)


def _pick_main_video(videos):
    with_src = [v for v in videos if v.get('src')]
    if not with_src:
        return None
    non_blur = [v for v in with_src if 'blured' not in (v.get('class') or '').split()
                and 'js-message_video_blured' not in (v.get('class') or '').split()]
    return non_blur[0] if non_blur else with_src[-1]


def _extract_thumb(style):
    m = _THUMB_RE.search(style or '')
    return _upgrade_https(m.group(2)) if m else None


def _extract_dimensions(wrap_style):
    wm = _WIDTH_RE.search(wrap_style or '')
    pm = _PADDING_RE.search(wrap_style or '')
    if not wm or not pm:
        return [], False
    width = int(wm.group(1))
    height = round(width * float(pm.group(1)) / 100.0)
    if width <= 0 or height <= 0:
        return [], False
    return [min(width, height)], height > width


def parse_telegram_embed(html_text, channel, msg_id, single=False):
    """Parse Telegram embed HTML into Pullclip media item dicts."""
    parser = _EmbedParser()
    parser.feed(html_text or '')
    parser.close()

    channel_name = _collapse_ws(parser.owner_parts) or _collapse_ws(parser.author_parts) or f'@{channel}'
    caption = _collapse_ws(parser.text_parts)

    items = []
    for p in parser.players:
        item_id = _item_id_from_href(p['href'], msg_id)
        title = caption or f'{channel_name} {item_id}'
        duration = _parse_duration(_collapse_ws(p['duration_parts']))
        kind = p['kind']

        if kind == 'video':
            v = _pick_main_video(p['videos'])
            if not v:
                continue
            is_gif = ('autoplay' in v and 'loop' in v and duration is None and not p['has_play'])
            heights, vertical = _extract_dimensions(p['wrap_style'])
            items.append({
                'id': item_id,
                'media_url': v['src'],
                'media_type': 'gif' if is_gif else 'video',
                'ext': 'mp4',
                'title': title,
                'uploader': channel_name,
                'duration': duration,
                'thumbnail': _extract_thumb(p['thumb_style']),
                'heights': heights,
                'vertical': vertical,
                'gif_ok': True,
                'native_gif': is_gif,
                'gif_kind': 'telegram' if is_gif else None,
                'audio_only': False,
            })
        elif kind == 'roundvideo':
            v = _pick_main_video(p['videos'])
            if not v:
                continue
            items.append({
                'id': item_id,
                'media_url': v['src'],
                'media_type': 'roundvideo',
                'ext': 'mp4',
                'title': title,
                'uploader': channel_name,
                'duration': duration,
                'thumbnail': _extract_thumb(p['thumb_style']),
                'heights': [],
                'vertical': False,
                'gif_ok': True,
                'native_gif': False,
                'gif_kind': None,
                'audio_only': False,
            })
        elif kind == 'voice':
            a = next((x for x in p['audios'] if x.get('src')), None)
            if not a:
                continue
            items.append({
                'id': item_id,
                'media_url': a['src'],
                'media_type': 'voice',
                'ext': 'ogg',
                'title': title,
                'uploader': channel_name,
                'duration': duration,
                'thumbnail': None,
                'heights': [],
                'vertical': False,
                'gif_ok': False,
                'native_gif': False,
                'gif_kind': None,
                'audio_only': True,
            })

    if single and len(items) > 1:
        matched = [it for it in items if it['id'] == msg_id]
        if matched:
            items = matched

    if not items:
        err_text = _collapse_ws(parser.error_parts)
        if err_text:
            raise ValueError('Telegram post not found or belongs to a private channel.')
        if parser.saw_too_big or 'media is too big' in (html_text or '').lower():
            raise ValueError('This Telegram video is too big for web preview (Telegram limits web embeds to ~20 MB).')
        raise ValueError('No video, GIF, or audio found in that Telegram post.')

    return items


def fetch_telegram_post(url, ssl_context=None, user_agent=None, timeout=20):
    """Fetch a public Telegram post embed page and return (parsed_url, items)."""
    parsed = parse_telegram_url(url)
    headers = {'User-Agent': user_agent} if user_agent else {}
    req = urllib.request.Request(parsed['embed_url'], headers=headers)
    with urllib.request.urlopen(req, timeout=timeout, context=ssl_context) as resp:
        html_text = resp.read().decode('utf-8', 'replace')
    items = parse_telegram_embed(html_text, parsed['channel'], parsed['msg_id'], single=parsed['single'])
    return parsed, items
