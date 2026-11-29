#!/usr/bin/env python3
"""Exercise a word hop while an idle timer fires, using the actual renderer."""
import os
import pathlib
import pty
import re
import select
import sys
import tempfile
import time

root = pathlib.Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as tmp:
    tmp = pathlib.Path(tmp)
    scripts = tmp / 'scripts'
    scripts.mkdir()
    (scripts / 'lib').symlink_to(root / 'scripts/lib', target_is_directory=True)
    scene_code = (root / 'scripts/scene.sh').read_text()
    marker = 'POEM_HOP_STAGE[$winner]=1\n'
    assert scene_code.count(marker) == 1
    # Force an idle deadline to coincide with the word choice; production code
    # remains unchanged and the test checks the renderer's real layer plans.
    scene_code = scene_code.replace(marker, marker +
        '                            POEM_IDLE_AIR[$winner]=0\n'
        '                            POEM_DUE[$winner]=$NOW\n')
    runner = scripts / 'scene.sh'
    runner.write_text(scene_code)
    scene = tmp / 'scene.txt'
    scene.write_text('poem act1\n')
    bindir = tmp / 'bin'
    bindir.mkdir()
    wrapper = bindir / 'awk'
    wrapper.write_text('''#!/usr/bin/env bash
plan=""; render=0
for arg in "$@"; do
    [[ $arg == PLAN=* ]] && plan=${arg#PLAN=}
    [[ $arg == */render.awk ]] && render=1
done
if (( render )) && [[ -n $plan ]] && grep -q '^sp ' "$plan"; then
    { echo FRAME; cat "$plan"; printf 'ARGS'; printf ' <%s>' "$@"; echo; } >> "$POEM_PLAN_LOG"
fi
exec /usr/bin/awk "$@"
''')
    wrapper.chmod(0o755)
    log = tmp / 'plans.log'
    scores = {}
    for line in (root / 'scripts/lib/poemwords.txt').read_text().splitlines():
        parts = line.split(',')
        if len(parts) == 4 and all(x.isdigit() for x in parts[1:]):
            scores[parts[0]] = list(map(int, parts[1:]))
    pid, fd = pty.fork()
    if pid == 0:
        os.environ.update(DDLC_ROOT=str(root), DDLC_FS_DIR=str(tmp / 'fs'),
                          POEM_PLAN_LOG=str(log), PATH=str(bindir) + ':' + os.environ['PATH'])
        os.execv('/bin/bash', ['bash', str(runner), '--cols', '197', '--rows', '55', str(scene)])
    output = bytearray()
    def drain(seconds):
        until = time.monotonic() + seconds
        while time.monotonic() < until:
            if select.select([fd], [], [], .05)[0]:
                try: output.extend(os.read(fd, 65536))
                except OSError: break
    try:
        drain(.8)
        os.write(fd, b'\x1b[B')
        drain(.5)
        matches = re.findall(rb'\x1b\[12;73H\x1b\[0m\x1b\[1m\x1b\[4m\x1b\[38;2;255;255;255m\x1b\[48;2;0;0;0m([^\x1b]+)', output)
        assert matches, 'no highlighted word'
        pink = b'\x1b[38;2;255;106;193m'
        assert b'\x1b[11;71H\x1b[0m' + pink + '┌'.encode() in output, 'missing pink top outline'
        assert b'\x1b[13;71H\x1b[0m' + pink + '└'.encode() in output, 'missing pink bottom outline'
        assert b'\x1b[12;71H\x1b[0m' + pink + '│'.encode() in output, 'missing left edge'
        assert b'\x1b[12;72H\x1b[0m\x1b[48;2;0;0;0m' + b' ' * (len(matches[-1]) + 2) in output, 'notebook visible inside the outline'
        right = 73 + len(matches[-1]) + 1
        assert (f'\x1b[12;{right}H' + '│').encode() in output, 'missing right edge'
        winner = ('sayori', 'natsuki', 'yuri')[scores[matches[-1].decode()].index(3)]
        before = log.read_text().split('FRAME\n')[-1]
        start = re.search(r'^sp \d+ ' + winner + r' (\d+) (\d+)', before, re.M)
        assert start, before
        start_x, floor_y = map(int, start.groups())
        os.write(fd, b' ')
        drain(2.5)
        frames = log.read_text().split('FRAME\n')
        hops = []
        for frame in frames:
            m = re.search(r'^sp \d+ ' + winner + r' (\d+) (\d+)', frame, re.M)
            if m and ('/' + winner + 'hop1.ans>') in frame:
                hops.append(tuple(map(int, m.groups())))
        assert hops, 'hop sprite was not used'
        assert any(y == floor_y - 3 for x, y in hops), (floor_y, hops)
        assert any(abs(x - start_x) == 1 for x, y in hops), (start_x, hops)
        last = frames[-1]
        assert ('/' + winner + '1.ans>') in last and ('/' + winner + 'hop1.ans>') not in last, last
        for key in (b'q', b'Q', b'\x1b'):
            os.write(fd, key)
            drain(.2)
            assert os.waitpid(pid, os.WNOHANG)[0] == 0, 'poem closed on q or Escape'
        print('Word hop, idle movement, landing and ignored quit keys passed:', winner)
    finally:
        if pid:
            try:
                os.kill(pid, 9)
                os.waitpid(pid, 0)
            except ProcessLookupError:
                pass
