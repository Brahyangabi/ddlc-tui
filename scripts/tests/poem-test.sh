#!/usr/bin/env bash
# Test poem score persistence, save snapshots, route handoff and 20 choices.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export DDLC_ROOT=$root DDLC_FS_DIR=$tmp/fs
. "$root/scripts/lib/saves.sh"

poem_write_result 21 30 40
[[ $(poem_result_field winner) == yuri ]]
save_write 1 "$root/scripts/scenes/poemact1.txt" 1 MC
poem_write_result 60 40 20
[[ $(poem_result_field winner) == sayori ]]
save_restore_poem 1
[[ $(poem_result_field sayori) == 21 && $(poem_result_field natsuki) == 30 && $(poem_result_field yuri) == 40 && $(poem_result_field winner) == yuri ]]
[[ $(poem_winner 42 42 40) == sayori ]]
echo 'Score and save snapshot tests passed'

cat > "$tmp/route.txt" <<EOF
route natsuki $tmp/natsuki.txt
route yuri $tmp/yuri.txt
route sayori $tmp/sayori.txt
text WRONG_FALLTHROUGH
EOF
printf 'text YURI_ROUTE\n' > "$tmp/yuri.txt"
printf 'text NATSUKI_ROUTE\n' > "$tmp/natsuki.txt"
printf 'text SAYORI_ROUTE\n' > "$tmp/sayori.txt"
DDLC_TYPE_MS=0 bash "$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 "$tmp/route.txt" > "$tmp/output" 2> "$tmp/errors"
grep -q YURI_ROUTE "$tmp/output"
! grep -q NATSUKI_ROUTE "$tmp/output"
! grep -q SAYORI_ROUTE "$tmp/output"
! grep -q WRONG_FALLTHROUGH "$tmp/output"
echo 'Route handoff test passed'

# Exercise the actual TTY key path and compute independent expected totals from
# the list, rather than merely asserting that some score file was written. A
# strict mpv stub also checks that moving and choosing use different sounds.
mkdir -p "$tmp/bin"
ln -s "$root/scripts/tests/stub-mpv" "$tmp/bin/mpv"
export PATH="$tmp/bin:$PATH" STUB_MPV_LOG="$tmp/mpv.log"
python3 - "$root" "$tmp" <<'PY'
import os, pty, re, select, sys, time
root, temp = sys.argv[1:]
scores = {}
with open(root + '/scripts/lib/poemwords.txt') as f:
    for line in f:
        parts = line.strip().split(',')
        if len(parts) == 4 and all(x.isdigit() for x in parts[1:]):
            scores[parts[0]] = tuple(map(int, parts[1:]))
scene = temp + '/play.txt'
with open(scene, 'w') as f:
    f.write('poem act1\ntext POEM_COMPLETE\n')
pid, fd = pty.fork()
if not pid:
    os.execv(root + '/scripts/scene.sh', [root + '/scripts/scene.sh', '--cols', '197', '--rows', '55', scene])
buf = bytearray()
def wait_for(pattern, timeout=8):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        match = re.search(pattern, buf)
        if match:
            value = match.groups()
            del buf[:match.end()]
            return value
        if select.select([fd], [], [], .1)[0]:
            try: buf.extend(os.read(fd, 65536))
            except OSError: break
    raise AssertionError('Timed out waiting for ' + repr(pattern))
try:
    expected = [0, 0, 0]
    used = set()
    # q and a bare Escape do not end or advance the poem.
    wait_for(rb'\x1b\[5;130H\x1b\[0m\x1b\[38;2;255;255;255m1/20')
    for key in (b'q', b'\x1b'):
        os.write(fd, key)
        time.sleep(.15)
        assert not os.waitpid(pid, os.WNOHANG)[0], 'poem exited on q/Escape'
    # Wait for a redraw so the first turn follows the same path as later ones.
    os.write(fd, b'\x1b[B')
    (chosen,) = wait_for(rb'\x1b\[12;73H\x1b\[0m\x1b\[1m\x1b\[4m\x1b\[38;2;255;255;255m\x1b\[48;2;0;0;0m([^\x1b]+)')
    used.add(chosen)
    for i, point in enumerate(scores[chosen.decode()]): expected[i] += point
    os.write(fd, b' ')
    for count in range(2, 21):
        wait_for(rb'\x1b\[5;130H\x1b\[0m\x1b\[38;2;255;255;255m' + str(count).encode() + rb'/20')
        os.write(fd, b'\x1b[B')
        (chosen,) = wait_for(rb'\x1b\[12;73H\x1b\[0m\x1b\[1m\x1b\[4m\x1b\[38;2;255;255;255m\x1b\[48;2;0;0;0m([^\x1b]+)')
        assert chosen not in used, 'a chosen word appeared again'
        used.add(chosen)
        for i, point in enumerate(scores[chosen.decode()]): expected[i] += point
        os.write(fd, b' ' if count % 2 else b'\r')
    wait_for(b'POEM_COMPLETE')
    with open(temp + '/fs/game/poem-act1.txt') as f:
        actual = dict(line.strip().split('=', 1) for line in f)
    assert [int(actual[k]) for k in ('sayori', 'natsuki', 'yuri')] == expected, (actual, expected)
    winner = max(('sayori', 'natsuki', 'yuri'), key=lambda k: int(actual[k]))
    assert actual['winner'] == winner
    os.write(fd, b'q')
    _, status = os.waitpid(pid, 0)
    pid = 0
    assert os.waitstatus_to_exitcode(status) == 0
    with open(os.environ['STUB_MPV_LOG']) as f:
        log = f.read().splitlines()
    assert log.count('ONESHOT select1.ogg') == 20, log
    assert log.count('ONESHOT select2.ogg') == 20, log
    print('20-word selection and movement/choice sound tests passed:', expected, winner)
finally:
    if pid:
        try:
            os.kill(pid, 9)
            os.waitpid(pid, 0)
        except ProcessLookupError:
            pass
PY
