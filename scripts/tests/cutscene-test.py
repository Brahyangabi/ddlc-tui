#!/usr/bin/env python3
"""Cutscene fades, frame switches, dialogue, missing art and replay."""
import os
from pathlib import Path
import pty
import select
import shutil
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[2]
scripts = root / 'scripts'
source = (scripts / 'scene.sh').read_text()
needle = '\ndraw() {\n'
assert source.count(needle) == 1
source = source.replace(needle, '''
draw() {
    printf '%s|%s|%s|%s|%s|%s\\n' "${ln:-0}" "$CUTSCENE_NAME" "$CUTSCENE_FRAME" "$BG_LAYER_SET" "${A_VAR[natsuki]:-}" "$BG" >> "$TRACE_CUTSCENE"
    if [[ ${CUTSCENE_NAME:-} == sample && ${BG_LAYER_SET:-0} == 1 ]]; then
        if [[ $ln == 2 ]]; then printf '%s' "$BG_LAYER" > "${TRACE_CUTSCENE}_layer_${level}"; fi
        if [[ $ln == 4 || $ln == 6 ]]; then
            printf '%s|%s\\n' "$ln" "$level" >> "${TRACE_CUTSCENE}_blend"
            printf '%s' "$BG_LAYER" > "${TRACE_CUTSCENE}_blend_${ln}_${level}"
        fi
    fi
''')
with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder); art = tmp / 'assets'
    (art / 'cutscenes' / 'sample').mkdir(parents=True)
    (art / 'bgs').mkdir()
    (art / 'sprites').symlink_to(root / 'sprites', target_is_directory=True)
    for frame, color in [(1, '200;40;20'), (2, '30;180;60'), (3, '20;30;220')]:
        (art / 'cutscenes' / 'sample' / f'{frame}.ans').write_text(f'\x1b[38;2;{color}m\x1b[48;2;5;100;150m⣿⣿⣿\n')
    shutil.copy(art / 'cutscenes/sample/1.ans', art / 'bgs/room.ans')
    scene = tmp / 'scene.txt'
    scene.write_text('cast natsuki\ncutscene sample\ntext On frame one.\ncutscene progress\ntext On frame two.\ncutscene progress\ntext On frame three.\ncutscene progress\nbg room\ncutscene progress\ncutscene end\ncutscene progress\ntext Done.\n')
    with tempfile.NamedTemporaryFile(mode='w', dir=scripts, prefix='.cutscene-', suffix='.sh', delete=False) as f:
        f.write(source); program = Path(f.name)
    try:
        args = ['bash', str(program), '--cols', '60', '--rows', '20', '--frames', '1', '--move-ms', '0', '--appear-ms', '0']
        trace = tmp / 'trace'
        env = dict(os.environ, DDLC_ROOT=str(art), DDLC_FS_DIR=str(tmp / 'fs'), TRACE_CUTSCENE=str(trace), DDLC_TYPE_MS='0', TERM='xterm')
        pid, fd = pty.fork()
        if pid == 0: os.execvpe('bash', args + [str(scene)], env)
        output = b''
        try:
            # Advance the four dialogue lines, waiting for each to be painted.
            for line in (b'On frame one.', b'On frame two.', b'On frame three.', b'Done.'):
                deadline = time.monotonic() + 20
                while line not in output:
                    assert time.monotonic() < deadline, (line, output[-1000:])
                    if select.select([fd], [], [], .1)[0]: output += os.read(fd, 65536)
                output = b''
                os.write(fd, b' ')
            _, status = os.waitpid(pid, 0); pid = 0
            assert os.waitstatus_to_exitcode(status) == 0, status
        finally:
            if pid:
                os.kill(pid, 9); os.waitpid(pid, 0)
            os.close(fd)
        frames = [x.split('|') for x in trace.read_text().splitlines()]
        fade = [x for x in frames if x[0] == '2' and x[1] == 'sample']
        assert [x[3] for x in fade] == ['1'] * 5 + ['0'], fade
        assert all(x[4] == '' for x in fade), fade
        # Compare every actual cutscene fade layer to the title screen's real
        # _paint_art, including independent foreground and background colors.
        title = (scripts / 'title.sh').read_text()
        paint_art = title[title.index('_paint_art() {'):title.index('\n_paint_all() {')]
        for level in ('0.25', '0.45', '0.65', '0.82', '1'):
            cmd = 'here=$1; COLS=60; ROWS=20; TITLE_ART=$2; ' + paint_art + '\n_paint_art "$3" "$2"'
            expected = subprocess.check_output(['bash', '-c', cmd, 'test', str(scripts),
                                                str(art / 'cutscenes/sample/1.ans'), level])
            expected = expected.replace(b'\x1e', b'').replace(b'\r', b'').replace(b'\n', b'')
            actual = Path(str(trace) + '_layer_' + level).read_bytes()
            assert actual == expected, (level, actual, expected)
        for line, frame in [('4', '2'), ('6', '3')]:
            draws = [x for x in frames if x[0] == line]
            assert any(x[3] == '1' for x in draws), draws
            assert draws[-1][2:4] == [frame, '0'], draws
        blends = [entry.split('|') for entry in Path(str(trace) + '_blend').read_text().splitlines()]
        for line in ('4', '6'):
            values = [float(v) for ln, v in blends if ln == line]
            assert values and all(0 < v < 1 for v in values), blends
        # Verify a 50/50 frame really mixes both images' colors, rather than
        # fading one to black or merely swapping glyphs.
        plan = tmp / 'empty-plan'; plan.write_text('')
        mixed = subprocess.check_output(['awk', '-v', f'PLAN={plan}', '-v', 'TCOLS=60', '-v', 'TROWS=20',
                                        '-v', 'CUTSCENE_BLEND=0.5', '-f', str(scripts / 'lib/render.awk'),
                                        str(plan), str(art / 'cutscenes/sample/1.ans'),
                                        str(art / 'cutscenes/sample/2.ans')], env=dict(env, LC_ALL='C'))
        assert b'\x1b[38;2;115;110;40m' in mixed, mixed
        assert b'\x1b[48;2;5;100;150m' in mixed, mixed
        assert not [x for x in frames if x[0] == '8'], 'missing frame must not repaint or advance'
        # Replaying from a save reconstructs frame 2 and advances to 3 exactly
        # once without a fade; the queued background waits for cutscene end.
        trace.write_text('')
        run = subprocess.run(args + ['--no-wait', '--from-line', '5', str(scene)], env=env,
                             stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, check=True, timeout=30)
        frames = [x.split('|') for x in trace.read_text().splitlines()]
        assert any(x[0] == '5' and x[2:4] == ['2', '0'] for x in frames), frames
        assert any(x[0] == '6' and x[2:4] == ['3', '0'] for x in frames), frames
        assert b'missing frame sample/4.ans' in run.stderr, run.stderr
        assert b'no active cutscene' in run.stderr, run.stderr
        scene.write_text('cutscene missing\ncutscene ../sample\ntext Still running.\n')
        run = subprocess.run(args + ['--no-wait', str(scene)], env=env,
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True, timeout=30)
        assert b'missing frame missing/1.ans' in run.stderr and b'invalid name' in run.stderr, run.stderr
        assert b'Still running.' in run.stdout
        print('Cutscene fade, blended progress, dialogue, missing frames and replay passed')
    finally:
        program.unlink(missing_ok=True)
