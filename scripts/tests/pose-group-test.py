#!/usr/bin/env python3
"""Chained poses use one real frame, and survive hiding, missing art and replay."""
import os
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
scripts = root / 'scripts'
source = (scripts / 'scene.sh').read_text()
needle = '\ndraw() {\n'
assert source.count(needle) == 1
source = source.replace(needle, '''
draw() {
    printf '%s|%s|%s|%s|%s|%s\\n' "${ln:-0}" "${A_VAR[natsuki]:-}" "${A_VAR[monika]:-}" "${A_VAR[yuri]:-}" "${A_VAR[sayori]:-}" "${HIDDEN[monika]:-}" >> "$TRACE_POSES"
''')
scene_text = '''cast natsuki monika yuri sayori
natsuki pose schoolb monika pose mon1 yuri pose yuri2 sayori pose ori17
hide monika
natsuki pose q322 monika pose mon4 yuri pose missing_pose sayori pose ori18
unhide monika
cast none
natsuki pose schoolb monika pose mon1
cast natsuki monika
text Finished
'''
with tempfile.TemporaryDirectory() as tmp:
    scene = pathlib.Path(tmp) / 'scene.txt'
    scene.write_text(scene_text)
    with tempfile.NamedTemporaryFile(mode='w', dir=scripts, prefix='.pose-group-', suffix='.sh', delete=False) as f:
        f.write(source)
        program = pathlib.Path(f.name)
    try:
        for start in (0, 5):
            trace = pathlib.Path(tmp) / f'trace-{start}'
            env = dict(os.environ, DDLC_FS_DIR=tmp + '/fs', TRACE_POSES=str(trace))
            result = subprocess.run(['bash', str(program), '--no-wait', '--cols', '197', '--rows', '55',
                                     '--frames', '1', '--move-ms', '0', '--appear-ms', '0',
                                     '--from-line', str(start), str(scene)], env=env,
                                    stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, check=True, timeout=40)
            assert b"no art called 'missing_pose'" in result.stderr, result.stderr
            frames = [row.split('|') for row in trace.read_text().splitlines()]
            def names(row): return [pathlib.Path(p).name if p else '' for p in row[1:5]]
            if start == 0:
                group = [row for row in frames if row[0] == '2']
                assert len(group) == 1, group
                assert names(group[0]) == ['schoolb.ans', 'mon1.ans', 'yuri2.ans', 'ori17.ans'], group
                group = [row for row in frames if row[0] == '4']
                assert len(group) == 1, group
                assert names(group[0]) == ['q322.ans', 'mon4.ans', 'yuri2.ans', 'ori18.ans'], group
                assert group[0][5] == '1', group
                assert not [row for row in frames if row[0] == '7'], 'offstage-only batch should not redraw'
            restored = [row for row in frames if row[0] == '5']
            assert restored and names(restored[0]) == ['q322.ans', 'mon4.ans', 'yuri2.ans', 'ori18.ans'], restored
            pending = [row for row in frames if row[0] == '8']
            assert pending and names(pending[-1])[:2] == ['schoolb.ans', 'mon1.ans'], pending
    finally:
        program.unlink(missing_ok=True)
print('Grouped poses repaint once and preserve hidden, offstage, missing-art and replay behavior')
