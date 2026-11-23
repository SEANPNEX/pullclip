"""Local web server for the downloader.

The native app (app.py) embeds it; it also runs standalone:  python -m pullclip.server [--lan] [--port N]
"""

import argparse
import json
import mimetypes
import os
import secrets
import socket
import subprocess
import sys
import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, unquote, urlparse

from .downloader import Engine, _clean_error, is_termux

WEB_DIR = Path(__file__).resolve().parent / 'web'
LOCAL_HOSTS = {'127.0.0.1', 'localhost', '::1'}
MAX_BODY = 64 * 1024
COOKIE = 'pullclip'


class Handler(BaseHTTPRequestHandler):
    engine: Engine = None
    lan = False
    native = False      # running inside the app window (vs. a browser tab)
    token = ''
    shared_text = None  # callable returning text shared into the app (Android)
    server_version = 'Pullclip'

    def log_message(self, *args):  # keep the console quiet
        pass

    # --- helpers ---

    def _host_ok(self):
        """Without --lan, only answer to localhost names (blocks DNS-rebinding from web pages)."""
        if self.lan:
            return True
        return urlparse('//' + (self.headers.get('Host') or '')).hostname in LOCAL_HOSTS

    def _authed(self):
        """Every launch gets a random token, handed to the page once and kept in a SameSite cookie,
        so other apps or sites on this device can't use the API."""
        for part in (self.headers.get('Cookie') or '').split(';'):
            name, _, value = part.strip().partition('=')
            if name == COOKIE and secrets.compare_digest(value, self.token):
                return True
        return False

    def _is_local_client(self):
        return self.client_address[0] in ('127.0.0.1', '::1')

    def _send(self, code, body=b'', ctype='application/json', headers=None):
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(body)

    def _json(self, code, obj):
        self._send(code, json.dumps(obj).encode())

    def _body(self):
        # Requiring a JSON content type forces a CORS preflight, so other sites can't POST here.
        if 'application/json' not in (self.headers.get('Content-Type') or ''):
            raise ValueError('Expected JSON.')
        length = int(self.headers.get('Content-Length') or 0)
        if length > MAX_BODY:
            raise ValueError('Request too large.')
        return json.loads(self.rfile.read(length) or b'{}')

    # --- routes ---

    def do_GET(self):
        if not self._host_ok():
            return self._send(403, b'Forbidden', 'text/plain')
        url = urlparse(self.path)
        query = parse_qs(url.query)
        if url.path == '/' and query.get('t') == [self.token]:
            cookie = f'{COOKIE}={self.token}; Path=/; HttpOnly; SameSite=Strict'
            return self._send(302, b'', 'text/plain', {'Location': '/', 'Set-Cookie': cookie})
        if not self._authed():
            return self._send(403, 'This link has expired — open Pullclip again (or use the link it printed).'.encode(),
                              'text/plain; charset=utf-8')
        if url.path in ('/', '/index.html'):
            return self._send(200, (WEB_DIR / 'index.html').read_bytes(), 'text/html; charset=utf-8')
        if url.path == '/api/status':
            local = self._is_local_client()
            return self._json(200, {**self.engine.status(), 'native': self.native and local,
                                    'can_open': local, 'can_reveal': local and self.engine.host.can_reveal and not is_termux()})
        if url.path == '/api/jobs':
            return self._json(200, self.engine.list_jobs())
        if url.path == '/api/shared':
            text = self.shared_text() if self.shared_text else None
            return self._json(200, {'text': text})
        if url.path == '/api/clipboard':
            return self._json(200, {'text': self.engine.host.clipboard() if self._is_local_client() else ''})
        if url.path.startswith('/files/'):
            return self._serve_file(unquote(url.path[len('/files/'):]), 'dl' in query)
        self._send(404, b'Not found', 'text/plain')

    do_HEAD = do_GET

    def do_POST(self):
        if not self._host_ok() or not self._authed():
            return self._send(403, b'Forbidden', 'text/plain')
        path = urlparse(self.path).path
        try:
            body = self._body()
            if path == '/api/probe':
                return self._json(200, self.engine.probe(body.get('url', ''), body.get('cookies_browser')))
            if path == '/api/download':
                return self._json(200, self.engine.start(body))
            if path == '/api/cancel':
                self.engine.cancel(body.get('id'))
                return self._json(200, {'ok': True})
            if path == '/api/remove':
                self.engine.remove(body.get('id'))
                return self._json(200, {'ok': True})
            if path in ('/api/open', '/api/reveal'):
                return self._open(body.get('id'), reveal=path.endswith('reveal'))
            self._json(404, {'error': 'Not found'})
        except Exception as e:
            self._json(400, {'error': _clean_error(e)})

    def _serve_file(self, name, as_download):
        path = self.engine.file_path(name)
        if not path:
            return self._send(404, b'Not found', 'text/plain')
        ctype = mimetypes.guess_type(path.name)[0] or 'application/octet-stream'
        disp = 'attachment' if as_download else 'inline'
        self.send_response(200)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(path.stat().st_size))
        self.send_header('Content-Disposition', f"{disp}; filename*=UTF-8''{quote(path.name)}")
        self.end_headers()
        if self.command == 'HEAD':
            return
        with open(path, 'rb') as f:
            while chunk := f.read(256 * 1024):
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    return

    def _open(self, job_id, reveal):
        if not self._is_local_client():
            return self._json(403, {'error': 'Only available on this device.'})
        ref = self.engine.job_ref(job_id) if job_id else str(self.engine.out_dir)
        if not ref:
            return self._json(404, {'error': 'File not found.'})
        (self.engine.host.reveal if reveal else self.engine.host.open)(ref)
        self._json(200, {'ok': True})


def serve(engine, port=0, lan=False, native=False, shared_text=None):
    """Start the server on a background thread. Returns (server, url-with-token)."""
    handler = type('BoundHandler', (Handler,), {
        'engine': engine, 'lan': lan, 'native': native,
        'token': secrets.token_urlsafe(18), 'shared_text': staticmethod(shared_text) if shared_text else None,
    })
    bind = '0.0.0.0' if lan else '127.0.0.1'
    server = None
    ports = [0] if port == 0 else range(port, port + 10)
    for p in ports:
        try:
            server = ThreadingHTTPServer((bind, p), handler)
            break
        except OSError:
            continue
    if not server:
        raise OSError(f'No free port between {port} and {port + 9}.')
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, f'http://127.0.0.1:{server.server_port}/?t={handler.token}'


def update_engine(wait=False):
    """Upgrade yt-dlp inside our venv. YouTube/X change often, so we do this weekly in the background."""
    if sys.prefix == sys.base_prefix:  # never touch a system/global Python
        return False
    marker = Path(sys.prefix) / '.last-update'
    if not wait and marker.exists() and time.time() - marker.stat().st_mtime < 7 * 86400:
        return False
    req = Path(__file__).resolve().parents[2] / 'requirements.txt'
    if not req.is_file():
        return False
    cmd = [sys.executable, '-m', 'pip', 'install', '-q', '--disable-pip-version-check', '-U', '-r', str(req)]

    def run():
        if subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
            marker.touch()
    if wait:
        run()
    else:
        threading.Thread(target=run, daemon=True).start()
    return True


def lan_ip():
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(('10.255.255.255', 1))
            return s.getsockname()[0]
    except OSError:
        return None


def open_browser(url):
    if is_termux():
        subprocess.Popen(['termux-open-url', url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        webbrowser.open(url)


def main():
    ap = argparse.ArgumentParser(description='Local video downloader (YouTube, Shorts, X, Bilibili, Telegram).')
    ap.add_argument('--port', type=int, default=8765)
    ap.add_argument('--lan', action='store_true', help='also accept connections from other devices on your network')
    ap.add_argument('--out', help='download folder')
    ap.add_argument('--no-browser', action='store_true', help="don't open the browser on start")
    ap.add_argument('--update', action='store_true', help='update yt-dlp now, then start')
    args = ap.parse_args()

    if args.update:
        print('Updating yt-dlp…')
        update_engine(wait=True)
        argv = [a for a in sys.argv[1:] if a != '--update']
        os.execv(sys.executable, [sys.executable, '-m', 'pullclip.server', *argv])  # restart with the new version
    update_engine()  # weekly, in the background; takes effect next launch

    engine = Engine(args.out)
    server, url = serve(engine, args.port, lan=args.lan)
    st = engine.status()
    print(f'\n  Pullclip is running at  {url}')
    if args.lan and (ip := lan_ip()):
        print(f'  On your phone / other devices:  {url.replace("127.0.0.1", ip)}')
    print(f'  Saving to {st["out_dir"]}')
    if not st['ffmpeg']:
        print('  ! ffmpeg not found — GIF and HD merging are disabled.')
    print('  Press Ctrl+C to quit.\n')

    if not args.no_browser:
        threading.Timer(0.4, open_browser, args=(url,)).start()
    try:
        while True:
            time.sleep(3600)
    except KeyboardInterrupt:
        print('Bye!')
        server.shutdown()


if __name__ == '__main__':
    main()
