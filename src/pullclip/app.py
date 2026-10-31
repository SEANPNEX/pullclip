"""Native app: runs the local server and shows the UI in a system WebView window."""

import os
import threading

import toga
from toga.platform import current_platform
from toga.style import Pack

from . import updater

ANDROID = current_platform == 'android'  # sys.platform says 'linux' there

# One engine + server per process. Android starts a fresh activity (and re-runs this app) when a
# link is shared in while Pullclip is already open; it should reuse the running downloads.
_running = {}


class Pullclip(toga.App):
    def startup(self):
        # Packaged Python has no system CA store; use certifi's for yt-dlp, the updater, everything.
        import certifi
        os.environ.setdefault('SSL_CERT_FILE', certifi.where())

        # Load a newer yt-dlp downloaded on a previous run *before* anything imports it.
        engine_dir = self.paths.data / 'engine'
        updater.activate(engine_dir)
        threading.Thread(target=updater.check, args=(engine_dir,), daemon=True).start()

        from .downloader import Engine
        from .server import serve

        if _running:
            if ANDROID:
                _running['engine'].host.activity = self._impl.native  # intents/shares now come from here
        else:
            if ANDROID:
                from .host import AndroidHost
                host = AndroidHost(self._impl.native)
            else:
                from .host import DesktopHost
                host = DesktopHost()
            engine = Engine(host=host)
            _running['engine'] = engine
            _running['server'], _running['url'] = serve(engine, native=True,
                                                        shared_text=getattr(host, 'shared_text', None))
        self.engine, url = _running['engine'], _running['url']
        if os.environ.get('PULLCLIP_DEBUG'):
            print('Pullclip UI:', url, flush=True)

        # A plain Window (not MainWindow): no toolbar, and on Android no action bar.
        self.main_window = toga.Window(title=self.formal_name, size=(560, 840))
        self.main_window.content = toga.WebView(url=url, style=Pack(flex=1))
        self.main_window.show()


def main():
    return Pullclip('Pullclip', 'app.pullclip.pullclip')
