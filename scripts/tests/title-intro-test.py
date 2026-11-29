#!/usr/bin/env python3
"""Check startup order, holds, fades and missing-art fallback in a real PTY."""
import os
import pathlib
import pty
import re
import select
import signal
import tempfile
import time

root = pathlib.Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as tmp:
    art = pathlib.Path(tmp) / 'startscreens'
    art.mkdir()
    music = pathlib.Path(tmp) / 'music'
    music.mkdir()
    (music / '1.01 Theme.ogg').touch()
    bin_dir = pathlib.Path(tmp) / 'bin'
    bin_dir.mkdir()
    (bin_dir / 'mpv').symlink_to(root / 'scripts/tests/stub-mpv')
    log = pathlib.Path(tmp) / 'mpv.log'
    for filename, letter in [('teamsalvato.ans', 'T'), ('warning.ans', 'W'), ('startscreen1.ans', 'Z')]:
        (art / filename).write_text('\x1b[38;2;240;240;240m' + letter * 6 + '\x1b[0m\n')

    def run(missing=False):
        if missing:
            (art / 'teamsalvato.ans').unlink()
            (art / 'warning.ans').unlink()
        pid, fd = pty.fork()
        if pid == 0:
            env = dict(os.environ, DDLC_ROOT=tmp, DDLC_FS_DIR=tmp + '/fs', DDLC_MUSIC_FADE='0',
                       PATH=str(bin_dir) + os.pathsep + os.environ['PATH'], STUB_MPV_LOG=str(log))
            os.execve(str(root / 'scripts/title.sh'), [str(root / 'scripts/title.sh'),
                      '--cols', '80', '--rows', '24'], env)
        data = bytearray()
        times = {}
        try:
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline and b'New Game' not in data:
                if select.select([fd], [], [], .05)[0]:
                    try: chunk = os.read(fd, 65536)
                    except OSError: break
                    data.extend(chunk)
                    for letter in (b'TTTTTT', b'WWWWWW', b'ZZZZZZ'):
                        if letter in data and letter not in times:
                            times[letter] = time.monotonic()
                            if letter == b'TTTTTT' and not missing:
                                assert log.exists() and 'PLAYING 1.01' in log.read_text(), 'theme did not start before intro'
            assert b'New Game' in data, bytes(data[-1000:])
            assert re.search(rb'\x1b\[\d+;9H(?:\x1b\[[0-9;]*m)+New Game', data), 'menu is not at column 9'
            if missing:
                assert b'missing intro art:' in data and b'ZZZZZZ' in data
            else:
                assert all(letter in times for letter in (b'TTTTTT', b'WWWWWW', b'ZZZZZZ')), times
                assert times[b'WWWWWW'] - times[b'TTTTTT'] >= 2.5, times
                assert times[b'ZZZZZZ'] - times[b'WWWWWW'] >= 3, times
                assert b'\x1b[38;2;197;197;197mTTTTTT' in data, 'team fade missing'
                assert b'\x1b[38;2;60;60;60mWWWWWW' in data, 'warning fade missing'
                assert b'\x1b[38;2;60;60;60mZZZZZZ' in data, 'title fade missing'
            os.write(fd, b'q')
            end = time.monotonic() + 3
            while time.monotonic() < end:
                done, _ = os.waitpid(pid, os.WNOHANG)
                if done: pid = 0; break
                time.sleep(.05)
        finally:
            if pid:
                os.kill(pid, signal.SIGKILL)
                os.waitpid(pid, 0)
            os.close(fd)
    run()
    run(missing=True)
print('Startup art order, fades, holds and missing-art fallback passed')
