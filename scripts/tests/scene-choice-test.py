#!/usr/bin/env python3
"""Choice layout, keyboard navigation, save/load and actual branching via PTY."""
import os
from pathlib import Path
import pty
import re
import select
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder); scene = tmp / 'choice.txt'; target = tmp / 'target.txt'
    target.write_text('text TARGET_NATSUKI\n')
    scene.write_text(f'choice text: Who should I show my poem to first?\nchoice Sayori=missing.txt\nchoice Natsuki=_text BRANCH_LINE_ _next {target}_\nchoice Yuri={target}\nchoice Monika={target}\ntext MUST_NOT_RUN\n')
    env = dict(os.environ, DDLC_FS_DIR=str(tmp/'fs'), DDLC_TYPE_MS='0', TERM='xterm')
    args = [str(root/'scripts/scene.sh'), '--cols', '80', '--rows', '24', '--frames', '1', '--move-ms', '0', '--appear-ms', '0', str(scene)]
    output = subprocess.check_output(args[:-1] + ['--no-wait', str(scene)], env=env)
    assert b'Who should I show my poem to first?' in output
    assert b'MUST_NOT_RUN' not in output and b'TARGET_NATSUKI' not in output
    assert all(x in output for x in (b'Sayori', b'Natsuki', b'Yuri', b'Monika'))

    # Track terminal cells and their foreground/background colors.
    cells = [[[' ', None, None] for _ in range(80)] for _ in range(24)]
    row = col = 0; fg = bg = None; pending = ''
    def consume(data):
        global row, col, fg, bg, pending
        s = pending + data.decode('utf8', errors='replace'); pending = ''; i = 0
        while i < len(s):
            if s[i:i+2] == '\x1b[':
                m = re.match(r'\x1b\[([0-9;?]*)([A-Za-z])', s[i:])
                if not m: pending=s[i:]; break
                arg, code = m.groups(); i += len(m.group())
                if code == 'H':
                    try: row, col = (int(x)-1 for x in arg.split(';'))
                    except ValueError: pass
                elif code == 'm':
                    v = [int(x or 0) for x in arg.split(';')]
                    if v == [0]: fg = bg = None
                    elif len(v) >= 5 and v[:2] == [38,2]: fg=tuple(v[2:5])
                    elif len(v) >= 5 and v[:2] == [48,2]: bg=tuple(v[2:5])
                elif code == 'K' and 0 <= row < 24:
                    for j in range(max(0,col),80): cells[row][j]=[' ', fg, bg]
            elif s[i] == '\x1b': i += 2
            elif s[i] == '\r': col=0; i+=1
            elif s[i] == '\n': row+=1; i+=1
            else:
                if 0 <= row < 24 and 0 <= col < 80: cells[row][col]=[s[i],fg,bg]
                col+=1; i+=1
    pid, fd = pty.fork()
    if pid == 0: os.execve(args[0], args, env)
    raw = bytearray()
    def pump(seconds=.45):
        end = time.monotonic()+seconds
        while time.monotonic()<end:
            if select.select([fd], [], [], .05)[0]:
                try:
                    data=os.read(fd,65536); raw.extend(data); consume(data)
                except OSError: break
    def send(key, seconds=.45): os.write(fd,key); pump(seconds)
    def position(label):
        matches=[]
        for r,line in enumerate(cells):
            text=''.join(x[0] for x in line)
            if label in text: matches.append((r,text.index(label)))
        assert len(matches)==1, (label,matches)
        return matches[0]
    def selected(label):
        r,c=position(label); return cells[r][c][1:] == [(190,70,120),(255,225,238)]
    def wait_for(token, seconds=12):
        deadline=time.monotonic()+seconds
        while token not in raw and time.monotonic()<deadline: pump(.1)
        assert token in raw, (token,bytes(raw[-1000:]))
    try:
        wait_for(b'Who should I show my poem to first?'); pump(.5)
        positions=[position(x) for x in ('Sayori','Natsuki','Yuri','Monika')]
        assert [p[0] for p in positions] == [4, 6, 8, 10], positions
        for label,(r,c) in zip(('Sayori','Natsuki','Yuri','Monika'),positions):
            assert cells[r][c][1:] == [(0,0,0),(255,182,215)], (label,cells[r][c])
            pink=[i for i,x in enumerate(cells[r]) if x[2] == (255,182,215)]
            assert len(pink)==32 and pink[0]==24 and pink[-1]==55, (label,pink)
            assert abs((c+(len(label)-1)/2)-(pink[0]+pink[-1])/2)<=.5
        send(b'\n'); assert not any(selected(x) for x in ('Sayori','Natsuki','Yuri','Monika'))
        send(b'\x1b[A'); assert selected('Monika')
        send(b'\x1b[A'); assert selected('Yuri')
        send(b'\x1b[A'); assert selected('Natsuki')
        send(b'\x1b[A'); assert selected('Sayori')
        send(b'\n', 2); wait_for(b'That scene is not available yet.'); assert selected('Sayori')
        send(b'\x1b'); assert not any(selected(x) for x in ('Sayori','Natsuki','Yuri','Monika'))
        send(b'\x1b[A'); assert selected('Monika')
        send(b'\x1b[B'); assert not selected('Monika') # moves to Save/Load/Settings
        send(b'\n'); wait_for(b'What slot to save?')
        send(b'1'); send(b'\n', 2)
        save=tmp/'fs/game/saves/save-slot-1.txt'
        assert save.exists() and 'line=1\n' in save.read_text(), save.read_text() if save.exists() else bytes(raw[-1000:])
        send(b'\x1b[C'); send(b'\x1b[C'); send(b'\n'); wait_for(b'Text Speed')
        send(b'\x1b'); pump(.3)  # close Settings back to the button strip
        send(b'\x1b[A'); assert selected('Monika') # back from buttons to choices
        send(b'\x1b[B')  # back to the button strip, which starts on Save
        send(b'\x1b[C'); send(b'\n'); wait_for(b'What slot to load?')
        count = raw.count(b'Who should I show my poem to first?')
        send(b'1'); send(b'\n', 1)
        deadline = time.monotonic() + 10
        while raw.count(b'Who should I show my poem to first?') <= count and time.monotonic() < deadline: pump(.1)
        assert raw.count(b'Who should I show my poem to first?') > count, 'load did not restore choices'
        pump(1.5)  # allow the restored scene's fade-in to finish
        assert not any(selected(x) for x in ('Sayori','Natsuki','Yuri','Monika'))
        send(b'\x1b[A'); assert selected('Monika')
        send(b'\x1b[A'); assert selected('Yuri')
        send(b'\x1b[A'); assert selected('Natsuki')
        send(b'\n', 1); wait_for(b'BRANCH_LINE')
        for r, _ in positions:
            assert all(cell[2] not in ((255,182,215), (255,225,238)) for cell in cells[r]), (r, cells[r])
        send(b'\n', 1); wait_for(b'TARGET_NATSUKI')
        assert b'MUST_NOT_RUN' not in raw
        send(b'q'); _,status=os.waitpid(pid,0); pid=0
        assert os.waitstatus_to_exitcode(status)==0
    finally:
        if pid:
            try: os.kill(pid,9); os.waitpid(pid,0)
            except ProcessLookupError: pass
        os.close(fd)
    # Oversized labels are clipped within a compact box on narrow terminals.
    long_scene = tmp / 'long-choice.txt'
    long_scene.write_text('choice text: Pick one\nchoice A really extraordinarily long option name=missing.txt\n')
    out = subprocess.check_output([args[0], '--no-wait', '--cols', '24', '--rows', '24', str(long_scene)], env=env)
    options = re.findall(rb'\x1b\[\d+;\d+H\x1b\[48;2;255;182;215m\x1b\[38;2;0;0;0m([^\x1b]*)', out)
    assert len(options) == 1 and len(options[0]) == 19 and options[0].startswith(b'  A really '), options
    out = subprocess.check_output([args[0], '--no-wait', '--cols', '80', '--rows', '24', str(long_scene)], env=env)
    options = re.findall(rb'\x1b\[\d+;\d+H\x1b\[48;2;255;182;215m\x1b\[38;2;0;0;0m([^\x1b]*)', out)
    assert len(options) == 1 and len(options[0]) == 32, options
    # On a short terminal, moving the choices down must not cover the textbox.
    short_scene = tmp / 'short-choice.txt'
    short_scene.write_text('choice text: Pick\n' + ''.join(f'choice Item{i}=missing.txt\n' for i in range(8)))
    out = subprocess.check_output([args[0], '--no-wait', '--cols', '80', '--rows', '10', str(short_scene)], env=env)
    choice_rows = re.findall(rb'\x1b\[(\d+);\d+H\x1b\[48;2;255;182;215m\x1b\[38;2;0;0;0m', out)
    assert choice_rows and all(int(r) < 3 for r in choice_rows), choice_rows
    # Loading anywhere within the group reconstructs the full menu; no choice
    # or subsequent script line is silently selected during capture.
    for line in (1,2,4):
        out=subprocess.check_output(args[:-1]+['--no-wait','--from-line',str(line),'--save-slot','1',str(scene)], env=env)
        assert all(x in out for x in (b'Who should I show',b'Sayori',b'Natsuki',b'Yuri',b'Monika'))
        assert b'MUST_NOT_RUN' not in out and b'TARGET_NATSUKI' not in out
    print('Choice layout, unfocused start, arrows, Escape, save/load and branch handoff passed')
