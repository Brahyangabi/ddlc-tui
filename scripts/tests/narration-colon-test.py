#!/usr/bin/env python3
"""Explicit narration must never be parsed as a speaker or pose directive."""
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
scripts = root / 'scripts'
source = (scripts / 'scene.sh').read_text()
needle = 'show_line() {\n'
assert source.count(needle) == 1
source = source.replace(needle, needle + '''    printf '%s|%s|%s\\n' "$ln" "$1" "$2" >> "$TRACE_DIALOGUE"
''')
scene_text = '''text The whole way, my mind wanders back and forth between the four girls:
text A thought: another thought: done.
text I see <mc> pose dramatically: really!
text: Sayori pose ori18: not a pose.
slanted A slanted thought: surprise.
Sayori: Hello: again.
'''
with tempfile.TemporaryDirectory() as tmp:
    tmp = Path(tmp)
    scene = tmp / 'scene.txt'
    scene.write_text(scene_text)
    trace = tmp / 'trace'
    with tempfile.NamedTemporaryFile(mode='w', dir=scripts, prefix='.narration-', suffix='.sh', delete=False) as f:
        f.write(source)
        program = Path(f.name)
    try:
        env = dict(os.environ, DDLC_FS_DIR=str(tmp / 'fs'), TRACE_DIALOGUE=str(trace))
        subprocess.run(['bash', str(program), '--no-wait', '--cols', '100', '--rows', '24',
                        '--player', 'Alex', '--frames', '1', str(scene)], env=env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, check=True, timeout=30)
        lines = trace.read_text().splitlines()
        assert lines == [
            '1||The whole way, my mind wanders back and forth between the four girls:',
            '2||A thought: another thought: done.',
            '3||I see Alex pose dramatically: really!',
            '4||Sayori pose ori18: not a pose.',
            '5||A slanted thought: surprise.',
            '6|Sayori|Hello: again.',
        ], lines
    finally:
        program.unlink(missing_ok=True)
print('Colons, aliases and pose words in narration stay out of the nameplate')
