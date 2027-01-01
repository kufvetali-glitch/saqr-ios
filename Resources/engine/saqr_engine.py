"""Runs yt-dlp inside the app. Swift sends one JSON request and gets one JSON answer.

An iPhone app may not start other programs, so everything happens in this process: the site's JavaScript runs in
Apple's JavaScriptCore through `_saqr.js`, and joining sound and picture is done by the app itself.
"""
import json
import os
import re
import shutil
import sys
import threading
import traceback
import zipfile

import _saqr

HERE = os.path.dirname(os.path.abspath(__file__))
os.environ.setdefault('SSL_CERT_FILE', os.path.join(HERE, 'cacert.pem'))
_lock = threading.RLock()
_ready = False


class Cancelled(BaseException):
    pass


def _unpack(source, target):
    tmp = target + '.tmp'
    shutil.rmtree(tmp, ignore_errors=True)
    with zipfile.ZipFile(source) as z:
        z.extractall(tmp)  # zipfile itself drops ".." and absolute paths
    if not os.path.exists(os.path.join(tmp, 'yt_dlp', 'version.py')):
        raise OSError('bad engine file')
    shutil.rmtree(target, ignore_errors=True)
    os.rename(tmp, target)


def _version_of(folder):
    with open(os.path.join(folder, 'yt_dlp', 'version.py'), encoding='utf-8') as f:
        return re.search(r"__version__ = '([^']+)'", f.read()).group(1)


def _key(v):
    return [int(x) for x in re.findall(r'\d+', v)]


def do_start(r):
    """Unpacks the engine that came with the app, unless a newer one was already installed."""
    global _ready
    with _lock:
        if _ready:
            return do_version(r)
        home = r['home']
        os.makedirs(home, exist_ok=True)
        with zipfile.ZipFile(os.path.join(HERE, 'ytdlp.zip')) as z:
            bundled = re.search(r"__version__ = '([^']+)'", z.read('yt_dlp/version.py').decode()).group(1)
        have = [d for d in os.listdir(home) if os.path.exists(os.path.join(home, d, 'yt_dlp', 'version.py')) and not d.endswith('.tmp')]
        best = max(have, key=_key, default=None)
        if best is None or _key(best) < _key(bundled):
            _unpack(os.path.join(HERE, 'ytdlp.zip'), os.path.join(home, bundled))
            best = bundled
        for d in os.listdir(home):
            if d != best:
                shutil.rmtree(os.path.join(home, d), ignore_errors=True)
        try:
            _load(os.path.join(home, best))
        except Exception:
            if best == bundled:
                raise
            shutil.rmtree(os.path.join(home, best), ignore_errors=True)
            _unpack(os.path.join(HERE, 'ytdlp.zip'), os.path.join(home, bundled))
            _load(os.path.join(home, bundled))
        _ready = True
        return do_version(r)


def _load(folder):
    for name in list(sys.modules):
        if name.split('.')[0] in ('yt_dlp', 'yt_dlp_ejs', 'yt_dlp_plugins'):
            del sys.modules[name]
    sys.path[:] = [p for p in sys.path if not os.path.exists(os.path.join(p, 'yt_dlp'))]
    sys.path.insert(0, folder)
    import yt_dlp
    import yt_dlp.extractor.youtube  # noqa: F401
    from yt_dlp.extractor.youtube.jsc._builtin.ejs import EJSBaseJCP
    from yt_dlp.extractor.youtube.jsc.provider import JsChallengeProviderError, register_preference, register_provider
    from yt_dlp.extractor.youtube.pot._provider import BuiltinIEContentProvider

    @register_provider
    class AppleJCP(EJSBaseJCP, BuiltinIEContentProvider):
        PROVIDER_NAME = 'apple'
        JS_RUNTIME_NAME = 'apple'

        def is_available(self, /):
            return self._available

        def _run_js_runtime(self, stdin, /):
            try:
                return _saqr.js(stdin)
            except RuntimeError as e:
                raise JsChallengeProviderError(f'JavaScriptCore: {e}') from e

    @register_preference(AppleJCP)
    def preference(provider, requests):
        return 2000

    return yt_dlp.version.__version__


def do_version(r):
    import yt_dlp.version
    return yt_dlp.version.__version__


def do_install(r):
    """Puts a downloaded, already verified engine in place and switches to it."""
    with _lock:
        v = r['version']
        folder = os.path.join(r['home'], v)
        old = next((p for p in sys.path if os.path.exists(os.path.join(p, 'yt_dlp'))), None)
        _unpack(r['file'], folder)
        try:
            if _key(_load(folder)) != _key(v):
                raise OSError('unexpected version')
        except Exception:
            shutil.rmtree(folder, ignore_errors=True)
            if old:
                _load(old)
            raise
        return v


class _Log:
    def __init__(self):
        self.errors = []
        self.lines = []

    def debug(self, m):
        self.lines.append(m)

    info = debug

    def warning(self, m):
        self.lines.append('WARNING: ' + m)

    def error(self, m):
        self.errors.append(m)


def _ydl(r, args, **extra):
    import yt_dlp
    argv = ['--ignore-config', '--no-colors', '--socket-timeout', '20', '--cache-dir', r['cache'], '--no-js-runtimes', '--no-plugin-dirs', '--fixup', 'never']
    if r.get('cookies'):
        argv += ['--cookies', r['cookies']]
    opts = yt_dlp.parse_options(argv + args).ydl_opts
    log = _Log()
    opts.update(logger=log, quiet=True, noprogress=True, ignoreerrors=False, **extra)
    return yt_dlp.YoutubeDL(opts), log


def do_read(r):
    y, log = _ydl(r, ['-J', '--flat-playlist', '--playlist-items', '1:300', '--yes-playlist' if r.get('playlist') else '--no-playlist', '--', r['url']])
    with y:
        try:
            info = y.sanitize_info(y.extract_info(r['url'], download=False))
        except Exception as e:
            raise RuntimeError(str(e) or repr(e)) from e
    if not info:
        raise RuntimeError(log.errors[-1] if log.errors else 'ERROR: no video')
    if r.get('debug'):
        info['_saqr_log'] = log.lines
    return info


def do_challenge(r):
    """Solves the puzzle of YouTube's current player without opening a video. Only the automatic tests use it."""
    from yt_dlp.extractor.youtube.jsc.provider import JsChallengeRequest, JsChallengeType, NChallengeInput, SigChallengeInput
    y, log = _ydl(r, [])
    with y:
        ie = y.get_info_extractor('Youtube')
        ie.set_downloader(y)
        ie.initialize()
        page = y.urlopen('https://www.youtube.com/iframe_api').read().decode()
        player = re.search(r'player\\?/([0-9a-fA-F]{8})\\?/', page).group(1)
        url = f'https://www.youtube.com/s/player/{player}/player_ias.vflset/en_US/base.js'
        sig = ''.join(chr(i) for i in range(48, 48 + 74))
        done = ie._jsc_director.bulk_solve([
            JsChallengeRequest(JsChallengeType.N, NChallengeInput(url, ['ZdZIqFPQK-Ty8wId'])),
            JsChallengeRequest(JsChallengeType.SIG, SigChallengeInput(url, [sig]))])
        return {'player': player, 'solved': [x.output.results for _, x in done], 'log': log.lines[-6:] + log.errors}


def do_fetch(r):
    """Downloads streams that come in fragments. Each one becomes its own file; the app joins them."""
    done = {}

    def hook(d):
        f = str((d.get('info_dict') or {}).get('format_id'))
        done[f] = (int(d.get('downloaded_bytes') or 0), int(d.get('total_bytes') or d.get('total_bytes_estimate') or 0))
        if _saqr.progress(r['id'], sum(a for a, _ in done.values()), sum(b for _, b in done.values())):
            raise Cancelled

    args = ['-f', ','.join(r['formats']), '-N', str(r['connections']), '--retries', '10', '--fragment-retries', '10', '--no-mtime', '--no-part', '--no-warnings',
            '-o', os.path.join(r['dir'], 'out.%(format_id)s.%(ext)s')]
    if r.get('limitKB'):
        args += ['--limit-rate', f'{r["limitKB"]}K']
    path = os.path.join(r['dir'], 'info.json')
    with open(path, 'w', encoding='utf-8') as f:
        json.dump(r['info'], f)
    y, log = _ydl(r, args, progress_hooks=[hook])
    files = {}
    y.add_post_hook(lambda p: None)
    with y:
        try:
            y.download_with_info_file(path)
        except Cancelled:
            return {'cancelled': True}
        except Exception as e:
            raise RuntimeError(str(e) or repr(e)) from e
    for name in os.listdir(r['dir']):
        if name.startswith('out.') and not name.endswith(('.ytdl', '.part')) and '-Frag' not in name:
            files[name[4:].rsplit('.', 1)[0]] = os.path.join(r['dir'], name)
    out = [files[f] for f in r['formats'] if f in files]
    if len(out) != len(r['formats']):
        raise RuntimeError(log.errors[-1] if log.errors else 'ERROR: Unable to download')
    return {'files': out}


def call(text):
    r = json.loads(text)
    try:
        return json.dumps({'ok': globals()['do_' + r['op']](r)})
    except BaseException as e:
        return json.dumps({'error': str(e) or repr(e), 'trace': traceback.format_exc()[-3000:]})
