#!/usr/bin/env python3
"""Check popup positions and gaps using the real popup painter."""
import re
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[2]
base = '''
source scripts/lib/prompt.sh
source scripts/lib/scene-popup.sh
warn() { echo "$*" >&2; }
FASTFORWARD=0 COLS=50 ROWS=20
'''
def paint(body):
    output = subprocess.check_output(['bash', '-c', base + body + '\n_scene_popup_paint'], cwd=root).decode()
    cells = [[' '] * 50 for _ in range(20)]
    row = col = 0
    i = 0
    while i < len(output):
        if output[i:i+2] == '\x1b[':
            m = re.match(r'\x1b\[([0-9;]*)([A-Za-z])', output[i:])
            assert m, repr(output[i:i+30])
            if m.group(2) == 'H': row, col = [int(x)-1 for x in m.group(1).split(';')]
            i += len(m.group())
        else:
            assert 0 <= row < 20 and 0 <= col < 50, (row, col)
            cells[row][col] = output[i]
            col += 1; i += 1
    return [''.join(row) for row in cells]

def find(rows, text):
    found = [(r, row.index(text)) for r, row in enumerate(rows) if text in row]
    assert len(found) == 1, (text, found, rows)
    return found[0]

rows = paint("_scene_popup_add body 'Body copy<black>'\n_scene_popup_add title 'Title here<black>'\n_scene_popup_add buttons 'OK=close<white>'")
tr, tc = find(rows, 'Title here')
br, bc = find(rows, 'Body copy')
okr, okc = find(rows, 'OK')
assert tc == (50 - len('Title here')) // 2, rows[tr]
assert br == tr + 2 and not rows[tr+1].strip(), rows
assert okc == (50 - 2) // 2 and okr > br, rows[okr]
rows = paint("_scene_popup_add title 'Only title<white>'")
assert find(rows, 'Only title')[1] == (50-len('Only title'))//2
rows = paint("_scene_popup_add body 'Only body<white>'")
assert find(rows, 'Only body')[0] > 0
rows = paint("_scene_popup_add body 'Pick<white>'\n_scene_popup_add buttons 'First=close, Second=close, Third=close<white>'")
positions = [find(rows, x) for x in ('First', 'Second', 'Third')]
assert len({r for r, _ in positions}) == 1, positions
r = positions[0][0]
assert rows[r].strip() == 'First    Second    Third', rows[r]
assert positions[0][1] + (positions[-1][1] + len('Third')) in (49, 50), rows[r]
# Narrow view wraps the button group, retaining all options on centered rows.
rows = paint("COLS=22\n_scene_popup_add body 'Pick<white>'\n_scene_popup_add buttons 'First=close, Second=close, Third=close<white>'")
positions = [find(rows, x) for x in ('First', 'Second', 'Third')]
assert positions[2][0] > positions[0][0], positions
print('Centered title, blank separator, centered single and multiple buttons passed')
