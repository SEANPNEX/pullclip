"""Platform glue: where files go, how to open them, clipboard, and (on Android) the bundled ffmpeg."""

import os
import subprocess
import sys
from pathlib import Path


class DesktopHost:
    """macOS / Windows / Linux: files stay in the download folder; open them with the system."""
    platform = sys.platform
    can_reveal = True

    def ffmpeg(self):
        return None  # downloader.find_tool() already checks the bundled ./bin folder and PATH

    def out_dir(self):
        return None  # downloader.default_output_dir()

    def export(self, path, mode):
        return {'location': str(path.parent), 'ref': str(path)}

    def open(self, ref):
        if sys.platform == 'darwin':
            subprocess.Popen(['open', ref])
        elif os.name == 'nt':
            os.startfile(ref)  # noqa: S606 — opens with the default app
        else:
            subprocess.Popen(['xdg-open', ref])

    def reveal(self, ref):
        path = Path(ref)
        if sys.platform == 'darwin':
            cmd = ['open', '-R', ref] if path.is_file() else ['open', ref]
        elif os.name == 'nt':
            cmd = ['explorer', f'/select,{ref}'] if path.is_file() else ['explorer', ref]
        else:
            cmd = ['xdg-open', str(path.parent if path.is_file() else path)]
        subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def clipboard(self):
        try:
            if sys.platform == 'darwin':
                return subprocess.run(['pbpaste'], capture_output=True, text=True, timeout=3).stdout
            if os.name == 'nt':
                return subprocess.run(['powershell', '-NoProfile', '-Command', 'Get-Clipboard'],
                                      capture_output=True, text=True, timeout=5,
                                      creationflags=getattr(subprocess, 'CREATE_NO_WINDOW', 0)).stdout
            return subprocess.run(['xclip', '-o', '-selection', 'clipboard'], capture_output=True, text=True, timeout=3).stdout
        except (OSError, subprocess.SubprocessError):
            return ''


class AndroidHost:
    """Android (Chaquopy): ffmpeg comes from the APK's native libs; results are saved via MediaStore."""
    platform = 'android'
    can_reveal = False

    # mode -> (MediaStore collection class, folder, mime by extension)
    TARGETS = {
        'video': ('android.provider.MediaStore$Video$Media', 'Movies/Pullclip'),
        'gif': ('android.provider.MediaStore$Images$Media', 'Pictures/Pullclip'),
        'audio': ('android.provider.MediaStore$Audio$Media', 'Music/Pullclip'),
    }
    MIMES = {'.mp4': 'video/mp4', '.webm': 'video/webm', '.mkv': 'video/x-matroska', '.gif': 'image/gif',
             '.mp3': 'audio/mpeg', '.m4a': 'audio/mp4', '.opus': 'audio/ogg', '.ogg': 'audio/ogg'}

    def __init__(self, activity):
        self.activity = activity
        self.ctx = activity.getApplicationContext()

    def out_dir(self):
        # Private working folder; finished files are copied to shared storage and removed from here.
        return Path(str(self.ctx.getFilesDir())) / 'downloads'

    def ffmpeg(self):
        """Our ffmpeg ships in the APK as lib/arm64-v8a/libffmpeg.so: Android only allows executing
        files from the app's native-library dir. It's a single static binary (scripts/build_ffmpeg.sh)."""
        exe = Path(str(self.ctx.getApplicationInfo().nativeLibraryDir)) / 'libffmpeg.so'
        return str(exe) if exe.is_file() else None

    def export(self, path, mode):
        from java import jclass, jint
        ContentValues = jclass('android.content.ContentValues')
        Columns = jclass('android.provider.MediaStore$MediaColumns')
        collection_cls, folder = self.TARGETS.get(mode, self.TARGETS['video'])
        collection = jclass(collection_cls).EXTERNAL_CONTENT_URI
        resolver = self.ctx.getContentResolver()

        values = ContentValues()
        values.put(Columns.DISPLAY_NAME, path.name)
        values.put(Columns.MIME_TYPE, self.MIMES.get(path.suffix.lower(), 'application/octet-stream'))
        values.put(Columns.RELATIVE_PATH, folder)
        values.put(Columns.IS_PENDING, jint(1))  # jint picks put(String, Integer)
        uri = resolver.insert(collection, values)
        if uri is None:
            raise RuntimeError('Could not save to shared storage.')
        out = resolver.openOutputStream(uri)
        try:
            with open(path, 'rb') as f:
                while chunk := f.read(1 << 20):
                    out.write(chunk)
        finally:
            out.close()
        values.clear()
        values.put(Columns.IS_PENDING, jint(0))
        resolver.update(uri, values, None, None)
        path.unlink(missing_ok=True)
        return {'location': folder, 'ref': uri.toString()}

    def open(self, ref):
        from java import jclass
        Intent = jclass('android.content.Intent')
        Uri = jclass('android.net.Uri')
        uri = Uri.parse(ref)
        intent = Intent(Intent.ACTION_VIEW)
        intent.setDataAndType(uri, self.ctx.getContentResolver().getType(uri))
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK)
        self.activity.startActivity(Intent.createChooser(intent, None).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    def reveal(self, ref):
        self.open(ref)

    def clipboard(self):
        from java import jclass
        Context = jclass('android.content.Context')
        clip = self.ctx.getSystemService(Context.CLIPBOARD_SERVICE).getPrimaryClip()
        if clip is None or clip.getItemCount() == 0:
            return ''
        text = clip.getItemAt(0).coerceToText(self.ctx)
        return str(text) if text is not None else ''

    def shared_text(self):
        """Text from a 'Share → Pullclip' intent that launched the app, if any."""
        from java import jclass
        Intent = jclass('android.content.Intent')
        intent = self.activity.getIntent()
        if intent is not None and intent.getAction() == Intent.ACTION_SEND:
            text = intent.getStringExtra(Intent.EXTRA_TEXT)
            intent.setAction('')  # don't re-handle on rotation/restart
            return str(text) if text else None
        return None
