#!/usr/bin/env python3
"""Exercise real scene state and save replay across intrusion and exit."""
import os
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
scripts = root / 'scripts'
source = (scripts / 'scene.sh').read_text()
needle = '    _run_line "$line"\n    (( ROUTE_HANDOFF )) && break'
assert needle in source
instrumented = source.replace(needle, '''    _run_line "$line"
    printf '%s %s %s\\n' "$ln" "${A_POS[natsuki]:-missing}" "${A_POS[sayori]:-missing}" >> "$TRACE_POS"
    (( ROUTE_HANDOFF )) && break''')
with tempfile.TemporaryDirectory() as tmp:
    scene = pathlib.Path(tmp) / 'scene.txt'
    scene.write_text('cast natsuki\nintrude sayori\ntext Hi\nstopintrude sayori\ntext Done\n')
    # The script must sit beside scene.sh so its relative library paths work.
    with tempfile.NamedTemporaryFile(mode='w', dir=scripts, prefix='.intrude-test-', suffix='.sh', delete=False) as f:
        f.write(instrumented)
        program = pathlib.Path(f.name)
    try:
        for start in (0, 4):
            trace = pathlib.Path(tmp) / f'trace-{start}'
            env = dict(os.environ, DDLC_FS_DIR=tmp + '/fs', TRACE_POS=str(trace))
            subprocess.run(['bash', str(program), '--no-wait', '--cols', '197', '--rows', '55',
                            '--frames', '1', '--move-ms', '0', '--appear-ms', '0',
                            '--from-line', str(start), str(scene)], env=env,
                           stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, check=True, timeout=30)
            lines = {int(x[0]): x[1:] for x in (row.split() for row in trace.read_text().splitlines())}
            initial, shifted, restored = (float(lines[i][0]) for i in (1, 2, 4))
            assert abs((shifted - initial) * 197 - 4) < .02, lines
            assert abs((restored - initial) * 197) < .02, lines
            assert lines[4][1] == 'missing', lines
    finally:
        program.unlink(missing_ok=True)
print('Real scene and save replay shift and restore correctly')
