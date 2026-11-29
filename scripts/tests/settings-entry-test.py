#!/usr/bin/env python3
"""Exercise both real Settings entry points through a terminal."""
import os
import pathlib
import pty
import select
import signal
import tempfile
import time

root = pathlib.Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as tmp:
    scene = pathlib.Path(tmp) / 'scene.txt'
    scene.write_text('text Hello.\n')
    env = dict(os.environ, DDLC_FS_DIR=tmp + '/fs', DDLC_TYPE_MS='0', DDLC_MUSIC_FADE='0')

    def exercise(args, keys):
        pid, fd = pty.fork()
        if pid == 0:
            os.execve(str(root / args[0]), [str(root / args[0]), *args[1:]], env)
        out = bytearray()
        def wait_for(fragment, timeout=25):
            deadline = time.monotonic() + timeout
            while fragment not in out and time.monotonic() < deadline:
                if select.select([fd], [], [], .1)[0]:
                    try: out.extend(os.read(fd, 65536))
                    except OSError: break
            assert fragment in out, (fragment, bytes(out[-1000:]))
        try:
            wait_for(keys[0])
            for key in keys[1:]:
                os.write(fd, key)
                time.sleep(.2)
            wait_for(b'Text Speed')
            assert b'Music Volume' in out and b'Sound Volume' in out and b'Mute All' in out
            os.write(fd, b'\x1b')
            time.sleep(.4)
            os.write(fd, b'q')
        finally:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
            os.close(fd)
    exercise(['scripts/scene.sh', '--cols', '80', '--rows', '24', str(scene)],
             [b'Hello.', b'\x1b[B', b'\x1b[C', b'\x1b[C', b'\r'])
    exercise(['scripts/title.sh', '--cols', '197', '--rows', '55'],
             [b'Settings', b'\x1b[B', b'\x1b[B', b'\x1b[B', b'\r'])
print('Settings opens from scene and title')
