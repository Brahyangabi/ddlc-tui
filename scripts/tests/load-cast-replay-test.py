#!/usr/bin/env python3
"""Loading must not resurrect faded-out actors or stale exited intruders."""
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
scripts = root / 'scripts'
source = (scripts / 'scene.sh').read_text()
needle = '    _run_line "$line"\n    (( ROUTE_HANDOFF )) && break'
assert needle in source
source = source.replace(needle, '''    _run_line "$line"
    printf '%s|%s|%s|%s|%s\\n' "$ln" "${A_VAR[sayori]:-}" "${A_ALPHA[sayori]:-}" "${HIDDEN[sayori]:-}" "${T_ALPHA[sayori]:-}" >> "$TRACE_CAST"
    (( ROUTE_HANDOFF )) && break''')
scene_text = '''sayori pose ori1
intrude sayori
stopintrude sayori
sayori pose ori17
intrude sayori
hide sayori
stopintrude sayori
cast sayori
unhide sayori
cast none
unhide sayori
sayori pose ori18
intrude sayori
text At the saved line.
'''
with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    scene = tmp / 'scene.txt'; scene.write_text(scene_text)
    with tempfile.NamedTemporaryFile(mode='w', dir=scripts, prefix='.load-cast-', suffix='.sh', delete=False) as f:
        f.write(source); program = Path(f.name)
    try:
        snapshots = {}
        for start in (0, 4, 8, 11, 12, 13, 14):
            trace = tmp / str(start)
            env = dict(os.environ, DDLC_FS_DIR=str(tmp / 'fs'), TRACE_CAST=str(trace))
            subprocess.run(['bash', str(program), '--no-wait', '--cols', '100', '--rows', '24',
                            '--frames', '1', '--move-ms', '0', '--appear-ms', '0',
                            '--from-line', str(start), str(scene)], env=env,
                           stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, check=True, timeout=40)
            states = {int(parts[0]): parts[1:] for parts in
                      (line.split('|') for line in trace.read_text().splitlines())}
            snapshots[start] = states
            assert states[10][:3] == ['', '', ''], (start, states[10])
            assert states[11][:3] == ['', '', ''], (start, states[11])
            assert states[13][0].endswith('ori18.ans') and states[13][1] == '1', (start, states[13])
        for start in (4, 8, 11, 12, 13, 14):
            for line in range(start, 15):
                assert snapshots[start][line][:3] == snapshots[0][line][:3], (start, line, snapshots[start][line], snapshots[0][line])
    finally:
        program.unlink(missing_ok=True)
print('Live and loaded cast agree across exits, hidden actors, recasting and repeated intrusions')
