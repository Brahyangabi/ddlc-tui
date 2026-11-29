#!/usr/bin/env python3
"""Borderless dialogue fills stay inside their geometry during redraws."""
import os
import pathlib
import pty
import select
import subprocess
import tempfile
import time

root = pathlib.Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as tmp:
    scene = pathlib.Path(tmp) / 'scene.txt'
    scene.write_text('text Hello there.\n')
    env = dict(os.environ, DDLC_FS_DIR=tmp + '/fs', DDLC_TYPE_MS='0')

    def screen(data, cols, rows=24):
        # Minimal terminal: cursor positioning, SGR and erase-to-end-of-line.
        s = data.decode('utf-8', errors='replace')
        cells = [[' ' for _ in range(cols)] for _ in range(rows)]
        colors = [[None for _ in range(cols)] for _ in range(rows)]
        row = col = 0
        background = None
        i = 0
        while i < len(s):
            if s[i] == '\x1b' and i + 1 < len(s) and s[i + 1] == '[':
                j = i + 2
                while j < len(s) and not ('@' <= s[j] <= '~'): j += 1
                if j == len(s): break
                command, arg = s[j], s[i + 2:j]
                if command in 'Hf':
                    p = arg.split(';')
                    try:
                        row = int(p[0] or 1) - 1
                        col = int(p[1] or 1) - 1 if len(p) > 1 else 0
                    except ValueError: pass
                elif command == 'm':
                    parts = arg.split(';') if arg else ['0']
                    n = 0
                    while n < len(parts):
                        if parts[n] == '0': background = None
                        elif parts[n] == '49': background = None
                        elif parts[n:n+2] == ['48', '2'] and n + 4 < len(parts):
                            background = tuple(map(int, parts[n+2:n+5])); n += 4
                        elif parts[n:n+2] == ['38', '2'] and n + 4 < len(parts): n += 4
                        n += 1
                elif command == 'K' and 0 <= row < rows:
                    for x in range(max(0, col), cols): cells[row][x] = ' '; colors[row][x] = background
                i = j + 1
                continue
            if s[i] == '\x1b':
                i += 2
                continue
            if s[i] == '\r': col = 0
            elif s[i] == '\n': row += 1
            elif ord(s[i]) >= 32:
                if 0 <= row < rows and 0 <= col < cols:
                    cells[row][col] = s[i]
                    colors[row][col] = background
                col += 1
            i += 1
        return cells, colors

    # Static frame: exercise the standard and minimum supported widths.
    for cols, left, right in ((80, 9, 71), (24, 1, 23)):
        out = subprocess.check_output([str(root / 'scripts/scene.sh'), '--no-wait',
                                       '--cols', str(cols), '--rows', '24', str(scene)], env=env)
        cells, colors = screen(out, cols)
        assert 'Hello there.' in ''.join(cells[14]), (cols, ''.join(cells[14]))
        assert 'Hello there.' not in ''.join(cells[15])
        row = cells[21]
        assert row[left - 1] == ' ' and row[right - 1] == ' ', (cols, ''.join(row))
        assert colors[21][left - 1] == colors[21][right - 1] == (255, 182, 215)
        assert 'Save  Load  Settings' in ''.join(row), (cols, ''.join(row))
    print('Borderless button strip preserves pink edges at normal and narrow widths')

    # Redraw a foreground-only background after dialogue and nameplate fills.
    # Every background frame must start with an SGR reset, not inherit pink or
    # white from the preceding box. The scene itself must still contain both.
    redraw = pathlib.Path(tmp) / 'redraw.txt'
    redraw.write_text('bg clubroom\nmc: Hello\nbg clubroom\ntext Again\n')
    out = subprocess.check_output([str(root / 'scripts/scene.sh'), '--no-wait',
                                   '--cols', '80', '--rows', '24', str(redraw)], env=env)
    assert b'\x1b[48;2;255;182;215m' in out, 'pink box missing'
    assert b'\x1b[48;2;255;255;255m' in out, 'white nameplate missing'
    assert out.count(b'\x1b[1;1H') >= 2
    assert out.count(b'\x1b[0m\x1b[1;1H') == out.count(b'\x1b[1;1H'), 'box colour leaks into stage redraw'
    print('Stage redraw resets dialogue background colours')

    # The one-row nameplate must be white all the way to its edges, without
    # coloring the row above it or the adjacent background.
    speaker = pathlib.Path(tmp) / 'speaker.txt'
    speaker.write_text('mc: Hello\n')
    out = subprocess.check_output([str(root / 'scripts/scene.sh'), '--no-wait',
                                   '--cols', '80', '--rows', '24', str(speaker)], env=env)
    cells, colors = screen(out, 80)
    assert all(colors[12][x] == (255, 255, 255) for x in range(8, 14)), colors[12][7:15]
    assert colors[12][7] != (255, 255, 255) and colors[12][14] != (255, 255, 255)
    assert all(colors[11][x] != (255, 255, 255) for x in range(8, 14))
    assert ''.join(cells[12][8:14]) == '  MC  '
    print('One-row nameplate covers its full width without leaking')

    # Interactive focus redraw must keep the pink strip bounded to the box.
    pid, fd = pty.fork()
    if pid == 0:
        os.execve(str(root / 'scripts/scene.sh'), [str(root / 'scripts/scene.sh'),
                  '--cols', '80', '--rows', '24', str(scene)], env)
    output = bytearray()
    def drain(seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if select.select([fd], [], [], .05)[0]:
                try: output.extend(os.read(fd, 65536))
                except OSError: break
    try:
        drain(.5)
        os.write(fd, b'\x1b[B')
        drain(.5)
        os.write(fd, b'\x1b[C')
        drain(.5)
        cells, colors = screen(output, 80)
        row = cells[21]
        assert row[8] == ' ' and row[70] == ' ', ''.join(row)
        assert colors[21][8] == colors[21][70] == (255, 182, 215)
        assert 'Save  Load  Settings' in ''.join(row), ''.join(row)
        os.write(fd, b'\x1b')
        drain(.3)
        os.write(fd, b'q')
        drain(.3)
        _, status = os.waitpid(pid, 0)
        pid = 0
        assert os.waitstatus_to_exitcode(status) == 0
        print('Focused button strip preserves the borderless box')
    finally:
        if pid:
            try: os.kill(pid, 9); os.waitpid(pid, 0)
            except ProcessLookupError: pass
