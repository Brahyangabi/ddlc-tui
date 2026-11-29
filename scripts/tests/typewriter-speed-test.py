#!/usr/bin/env python3
"""A real terminal should reveal the default line promptly, not fork per glyph."""
import os
import pathlib
import pty
import select
import signal
import tempfile
import time

root = pathlib.Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as tmp:
    scene = pathlib.Path(tmp) / 'line.txt'
    scene.write_text('text ' + 'A' * 40 + '\n')
    pid, fd = pty.fork()
    if pid == 0:
        env = dict(os.environ, DDLC_FS_DIR=tmp + '/fs')
        env.pop('DDLC_TYPE_MS', None)
        os.execve(str(root / 'scripts/scene.sh'), [str(root / 'scripts/scene.sh'),
                  '--cols', '80', '--rows', '24', str(scene)], env)
    try:
        data = bytearray()
        first = b'\x1b[15;12H\x1b[48;2;255;182;215m'
        last = b'\x1b[15;51H\x1b[48;2;255;182;215m'
        start = None
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline and last not in data:
            if select.select([fd], [], [], .05)[0]:
                data.extend(os.read(fd, 65536))
                if start is None and first in data:
                    start = time.monotonic()
        assert start is not None and last in data, 'typing did not reach the last character'
        elapsed = time.monotonic() - start
        assert elapsed < 1.5, f'default typing took {elapsed:.2f}s for 40 characters'
        os.write(fd, b'q')
        print(f'Default typing revealed 40 characters in {elapsed:.2f}s')
    finally:
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        os.close(fd)
