#!/usr/bin/env python3
"""Cutscene end restores/queues backgrounds and reconstructs them on load."""
import os
from pathlib import Path
import pty
import re
import select
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[2]
scripts = root / 'scripts'
source = (scripts / 'scene.sh').read_text()
needle = '    _run_line "$line"\n    (( ROUTE_HANDOFF )) && break'
assert needle in source
source = source.replace(needle, '''    _run_line "$line"
    printf '%s|%s|%s|%s|%s|%s\\n' "$ln" "$CUTSCENE_NAME" "$CUTSCENE_FRAME" "$BG" "$CUTSCENE_RETURN_BG" "${A_VAR[natsuki]:-}" >> "$TRACE_END"
    (( ROUTE_HANDOFF )) && break''')
needle = '\ndraw() {\n'
assert needle in source
source = source.replace(needle, '''
draw() {
    if [[ ${BG_LAYER_SET:-0} == 1 && ${ln:-0} == 4 ]]; then
        printf '%s|%s|%s\\n' "$CUTSCENE_NAME" "$BG" "${A_VAR[natsuki]:-}" >> "${TRACE_END}.fade"
        printf '%s' "$BG_LAYER" > "${TRACE_END}.layer"
    fi
''')
with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder); art = tmp / 'assets'
    (art / 'cutscenes/sample').mkdir(parents=True)
    (art / 'cutscenes/another').mkdir()
    (art / 'bgs').mkdir()
    (art / 'sprites').symlink_to(root / 'sprites', target_is_directory=True)
    def image(path, color): path.write_text(f'\x1b[38;2;{color}m\x1b[48;2;0;0;0m⣿⣿⣿\n')
    image(art / 'bgs/first.ans', '10;20;200')
    image(art / 'bgs/other.ans', '10;200;20')
    image(art / 'cutscenes/sample/1.ans', '200;10;20')
    image(art / 'cutscenes/sample/2.ans', '200;100;20')
    image(art / 'cutscenes/another/1.ans', '150;10;180')
    scene = tmp / 'scene.txt'; trace = tmp / 'trace'
    with tempfile.NamedTemporaryFile(mode='w', dir=scripts, prefix='.cutscene-end-', suffix='.sh', delete=False) as f:
        f.write(source); program = Path(f.name)
    args = ['bash', str(program), '--cols', '60', '--rows', '20', '--frames', '1', '--move-ms', '0', '--appear-ms', '0']
    env = dict(os.environ, DDLC_ROOT=str(art), DDLC_FS_DIR=str(tmp / 'fs'), TRACE_END=str(trace), DDLC_TYPE_MS='0', TERM='xterm')
    def run(text, start=0):
        scene.write_text(text); trace.write_text('')
        result = subprocess.run(args + ['--no-wait', '--from-line', str(start), str(scene)], env=env,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True, timeout=30)
        states = {int(p[0]): p[1:] for p in (line.split('|') for line in trace.read_text().splitlines())}
        return states, result.stderr
    try:
        text = ('bg first\ncast natsuki\ncutscene sample\ntext Over the cutscene\n'
                'bg other\ntext Still in the cutscene\ncutscene progress\n'
                'cast natsuki\ncutscene end\ntext Restored\n')
        for start in (0, 6, 7, 9, 10):
            states, err = run(text, start)
            assert states[5][0:3] == ['sample', '1', str(art / 'cutscenes/sample/1.ans')], (start, states[5])
            assert states[5][3] == str(art / 'bgs/other.ans'), states[5]
            assert states[7][0:3] == ['sample', '2', str(art / 'cutscenes/sample/2.ans')], states[7]
            assert states[9] == ['', '0', str(art / 'bgs/other.ans'), '', ''], states[9]
            assert states[10] == states[9], states[10]
            assert not err, err
        states, _ = run('bg first\ncutscene sample\ncutscene end\ntext Restored\n')
        assert states[3][2] == str(art / 'bgs/first.ans')
        states, _ = run('bg first\ncutscene sample\ncutscene another\ncutscene end\ntext Restored\n')
        assert states[4][2] == str(art / 'bgs/first.ans')
        states, _ = run('bg first\ncutscene sample\nbg none\ncutscene end\ntext Empty\n')
        assert states[4][0:4] == ['', '0', '', ''], states[4]
        states, _ = run('cutscene sample\ncutscene end\ntext Empty\n')
        assert states[2][0:4] == ['', '0', '', ''], states[2]
        states, err = run('bg first\ncutscene sample\nbg missing\ncutscene end\ncutscene end\ntext Done\n')
        assert states[4][2] == str(art / 'bgs/first.ans'), states[4]
        assert b'no such background' in err and b'cutscene end: no active cutscene' in err, err
        # The real interactive transition blends the active frame into the
        # queued room, with no characters, rather than snapping or fading black.
        scene.write_text('bg first\ncutscene sample\nbg other\ncutscene end\ntext Finished\n')
        trace.write_text('')
        pid, fd = pty.fork()
        if pid == 0: os.execvpe('bash', args + [str(scene)], env)
        output = b''
        try:
            deadline = time.monotonic() + 15
            while b'Finished' not in output:
                assert time.monotonic() < deadline, output[-1000:]
                if select.select([fd], [], [], .1)[0]: output += os.read(fd, 65536)
            os.write(fd, b' ')
            _, status = os.waitpid(pid, 0); pid = 0
            assert os.waitstatus_to_exitcode(status) == 0
        finally:
            if pid: os.kill(pid, 9); os.waitpid(pid, 0)
            os.close(fd)
        fade = Path(str(trace) + '.fade').read_text().splitlines()
        assert fade and all(x == f'sample|{art}/cutscenes/sample/1.ans|' for x in fade), fade
        layer = Path(str(trace) + '.layer').read_bytes()
        colors = [tuple(map(int, match)) for match in re.findall(rb'\x1b\[38;2;(\d+);(\d+);(\d+)m', layer)]
        assert any(r > 10 and g > 10 and b == 20 for r, g, b in colors), colors
        assert '⣿'.encode() in layer, layer
        assert trace.read_text().splitlines()[3].split('|')[1:5] == ['', '0', str(art / 'bgs/other.ans'), '']
        print('Cutscene end blends to previous or queued background; replay, blank and missing cases passed')
    finally:
        program.unlink(missing_ok=True)
