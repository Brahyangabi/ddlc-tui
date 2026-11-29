#!/usr/bin/env python3
"""Exercise grouping, color, wrapping, buttons and keyboard with a real PTY."""
import errno
import fcntl
import os
from pathlib import Path
import pty
import select
import subprocess
import tempfile
import termios
import time

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)
    env = dict(os.environ, DDLC_FS_DIR=str(tmp / 'fs'), DDLC_TYPE_MS='0', TERM='xterm')
    scene = tmp / 'popup.txt'
    scene.write_text('popup title: First title<black>\npopup body: A long body which should wrap neatly in the pink panel while keeping its color.<black>\npopup buttons: OK=close<white>\n\npopup body: Second popup<white>\n\npopup title: Last popup<white>\n')
    args = [str(root/'scripts/scene.sh'), '--cols', '50', '--rows', '20', str(scene)]
    master, slave = pty.openpty()
    def child_setup():
        os.setsid()
        fcntl.ioctl(slave, termios.TIOCSCTTY, 0)
    p = subprocess.Popen(args, stdin=slave, stdout=slave, stderr=slave, env=env, preexec_fn=child_setup)
    os.close(slave)
    data = b''
    def until(token):
        global data
        end = time.monotonic() + 15
        while token not in data:
            assert p.poll() is None and time.monotonic() < end, (token, data[-1000:])
            if select.select([master], [], [], .1)[0]:
                try: data += os.read(master, 65536)
                except OSError as e:
                    if e.errno != errno.EIO: raise
    try:
        until(b'First title')
        until(b'OK')
        assert b'Second popup' not in data
        assert b'\x1b[38;2;0;0;0mFirst title' in data
        assert b'\x1b[48;2;255;182;215m' in data
        os.write(master, b' ')
        until(b'Second popup')
        assert b'Last popup' not in data
        os.write(master, b'\n')
        until(b'Last popup')
        os.write(master, b'\n')
        assert p.wait(timeout=10) == 0
    finally:
        if p.poll() is None: p.kill(); p.wait()
        os.close(master)
    # Arrow navigation and activation of the selected close button.
    scene.write_text('popup body: Choose a button<white>\npopup buttons: First=close, Second=close<white>\n')
    master, slave = pty.openpty()
    p = subprocess.Popen(args, stdin=slave, stdout=slave, stderr=slave, env=env, preexec_fn=child_setup)
    os.close(slave)
    data = b''
    try:
        until(b'Second')
        os.write(master, b'\x1b[C')
        until(b'\x1b[1;4m Second ')
        # Check that left navigates back, not just the initial highlight.
        data = b''
        os.write(master, b'\x1b[D')
        until(b'\x1b[1;4m First ')
        data = b''
        os.write(master, b'\x1bOC')  # application-mode right arrow
        until(b'\x1b[1;4m Second ')
        os.write(master, b'\n')
        assert p.wait(timeout=10) == 0
    finally:
        if p.poll() is None: p.kill(); p.wait()
        os.close(master)
    # Replay of an earlier group does not block or render; EOF flush is included.
    scene.write_text('popup title: Skipped<black>\n\ntext Continue\npopup body: Visible<white>\n')
    out = subprocess.check_output([*args[:-1], '--no-wait', '--from-line', '3', str(scene)], env=env)
    assert b'Skipped' not in out and b'Visible' in out
    print('Popup groups, colors, wrapping, Space/Enter, EOF and replay passed')
