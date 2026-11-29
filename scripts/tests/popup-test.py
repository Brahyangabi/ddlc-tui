#!/usr/bin/env python3
"""Check the name and save/load panels, including focus and validation redraws."""
import pathlib
import re
import subprocess

root = pathlib.Path(__file__).resolve().parents[2]
title = (root / 'scripts/title.sh').read_text()
name_functions = title[title.index('_name_geom() {'):title.index('# ---- painting the stage')]


def render(script):
    output = subprocess.check_output(['bash', '-c', script], cwd=root).decode()
    foregrounds = re.findall(r'\x1b\[38;2;([0-9;]+)m', output)
    assert foregrounds and all(color == '255;255;255' for color in foregrounds), foregrounds
    cells = [[(' ', None) for _ in range(80)] for _ in range(24)]
    row = col = 0
    bg = None
    i = 0
    while i < len(output):
        if output[i:i+2] == '\x1b[':
            m = re.match(r'\x1b\[([0-9;]*)([A-Za-z])', output[i:])
            assert m, repr(output[i:i+30])
            args, code = m.groups()
            if code == 'H':
                row, col = (int(x) - 1 for x in args.split(';'))
            elif code == 'm':
                p = [int(x) for x in args.split(';')] if args else [0]
                if p == [0]: bg = None
                elif p[:2] == [48, 2]: bg = tuple(p[2:5])
            i += len(m.group())
        else:
            assert 0 <= row < 24 and 0 <= col < 80
            cells[row][col] = (output[i], bg)
            col += 1
            i += 1
    return cells


def panel(cells, top, left, width, height):
    pink = (255, 182, 215)
    for r in range(top, top + height):
        assert all(cells[r][c][1] == pink for c in range(left, left + width)), (r, cells[r])
        assert cells[r][left - 1][1] is None and cells[r][left + width][1] is None
        assert cells[r][left][0] == cells[r][left + width - 1][0] == ' '
    assert all(cells[r][c][0] == ' ' for r in (top, top + height - 1)
               for c in range(left, left + width))


base = f"source scripts/lib/prompt.sh; COLS=80; ROWS=24; PROMPT_TITLE='What slot to save? (1-56)'; PROMPT_VALUE=7; "
for focus in (0, 1, 2):
    cells = render(base + f"PROMPT_FOCUS={focus}; PROMPT_BAD=1; PROMPT_MSG='That slot is taken.'; _prompt_paint")
    panel(cells, 8, 21, 38, 6)
    assert 'What slot to save? (1-56)' in ''.join(c[0] for c in cells[9])
    assert 'That slot is taken.' in ''.join(c[0] for c in cells[11])
    assert 'OK' in ''.join(c[0] for c in cells[12])

name_base = "COLS=80; ROWS=24; PROMPT='Please enter your name:'; NAME_VALUE=Monika; esc_rev=$'\\e[7m'; esc_revoff=$'\\e[27m'; _blank() { printf '%*s' \"$1\" ''; }; _cells() { printf '%s' \"${#1}\"; };\n" + name_functions
for focus in (0, 1):
    cells = render(name_base + f'\nNAME_FOCUS={focus}; _paint_name')
    panel(cells, 9, 23, 34, 5)
    assert 'Please enter your name:' in ''.join(c[0] for c in cells[10])
    assert 'Monika' in ''.join(c[0] for c in cells[11])
    assert 'OK' in ''.join(c[0] for c in cells[12])
print('Pink borderless name and save/load panels passed')
