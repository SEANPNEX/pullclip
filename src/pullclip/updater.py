"""Keep yt-dlp fresh inside packaged apps.

YouTube and X change often and old yt-dlp versions stop working within weeks, so the app checks PyPI
at most once a day, downloads newer pure-Python wheels (hash-verified), and puts them in front of the
bundled copies on the next launch. Wheels are zip files, so Python imports straight from them.
"""

import hashlib
import json
import re
import sys
import time
import urllib.request
from importlib import metadata
from pathlib import Path

PACKAGES = ('yt-dlp', 'yt-dlp-ejs')
CHECK_EVERY = 24 * 3600


def _version_key(v):
    return tuple(int(x) for x in re.findall(r'\d+', v or '0'))


def _wheel_version(path):
    # yt_dlp-2026.10.26-py3-none-any.whl -> 2026.10.26
    return path.name.split('-')[1]


def _wheels(folder, package):
    return sorted(folder.glob(package.replace('-', '_') + '-*.whl'), key=lambda p: _version_key(_wheel_version(p)))


def activate(folder):
    """Call before importing yt_dlp: prefer a downloaded wheel when it's newer than the bundled one."""
    folder = Path(folder)
    for package in PACKAGES:
        wheels = _wheels(folder, package)
        if not wheels:
            continue
        try:
            bundled = metadata.version(package)
        except metadata.PackageNotFoundError:
            bundled = '0'
        newest = wheels[-1]
        if _version_key(_wheel_version(newest)) > _version_key(bundled):
            sys.path.insert(0, str(newest))


def check(folder):
    """Download newer wheels if PyPI has them. Safe to call on a background thread; never raises."""
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    stamp = folder / '.checked'
    if stamp.exists() and time.time() - stamp.stat().st_mtime < CHECK_EVERY:
        return
    for package in PACKAGES:
        try:
            _fetch_latest(folder, package)
        except Exception:
            pass  # offline or PyPI hiccup: try again tomorrow
    stamp.touch()


def _fetch_latest(folder, package):
    with urllib.request.urlopen(f'https://pypi.org/pypi/{package}/json', timeout=15) as r:
        info = json.load(r)
    latest = info['info']['version']
    have = [_wheel_version(p) for p in _wheels(folder, package)]
    try:
        have.append(metadata.version(package))
    except metadata.PackageNotFoundError:
        pass
    if any(_version_key(v) >= _version_key(latest) for v in have):
        return
    wheel = next(u for u in info['urls'] if u['packagetype'] == 'bdist_wheel' and u['filename'].endswith('-none-any.whl'))
    with urllib.request.urlopen(wheel['url'], timeout=60) as r:
        data = r.read()
    if hashlib.sha256(data).hexdigest() != wheel['digests']['sha256']:
        return
    tmp = folder / (wheel['filename'] + '.part')
    tmp.write_bytes(data)
    tmp.replace(folder / wheel['filename'])
    for old in _wheels(folder, package)[:-2]:  # keep the newest two
        old.unlink(missing_ok=True)
