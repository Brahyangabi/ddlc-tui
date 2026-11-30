#!/usr/bin/env bash
# Check inline italic spans in still frames, wrapping, and the typewriter.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export DDLC_FS_DIR=$tmp/fs
cat > "$tmp/scene.txt" <<'EOF'
mc: But not for, y-you know, *you!* Dummy...
text Before *two words* after *second* finish.
slanted This is all slanted.
text An unmatched * stays.
text Prefix *one two three four five six seven eight nine ten eleven twelve* suffix.
EOF
"$root/scripts/scene.sh" --no-wait --cols 50 --rows 24 "$tmp/scene.txt" > "$tmp/output" 2> "$tmp/error"
python3 - "$tmp/output" <<'PY'
import sys
s = open(sys.argv[1], 'rb').read()
for fragment in (b'\x1b[3myou!\x1b[23m', b'\x1b[3mtwo words\x1b[23m',
                 b'\x1b[3msecond\x1b[23m', b'\x1b[3mThis is all slanted.\x1b[23m',
                 b'An unmatched * stays.', b'\x1b[3mone two three four\x1b[23m',
                 b'\x1b[3mfive six seven eight nine\x1b[23m'):
    assert fragment in s, repr(fragment)
assert b'*you!*' not in s
assert b'\x1b[48;2;255;182;215m' in s, 'pink dialogue interior missing'
assert b'\x1b[38;2;255;255;255m' in s, 'white dialogue text missing'
assert b'\x1b[48;2;255;255;255m\x1b[38;2;55;22;46mMC' in s, 'nameplate text missing'
for fragment in ('┌', '┐', '├', '┴', '└', '┘', '│', '─'):
    assert fragment.encode() not in s, 'unexpected box border ' + fragment
print('Inline italic, wrapping and borderless dialogue passed')
PY
python3 - "$root" "$tmp" <<'PY'
import os, pty, select, sys, time
root, tmp = sys.argv[1:]
scene = tmp + '/typing.txt'
open(scene, 'w').write('text A *test* end.\n')
pid, fd = pty.fork()
if pid == 0:
    os.environ['DDLC_TYPE_MS'] = '1'
    os.execv(root + '/scripts/scene.sh', [root + '/scripts/scene.sh', '--cols', '80', '--rows', '24', scene])
out = bytearray()
try:
    end = time.monotonic() + 8
    while time.monotonic() < end and b'\x1b[3mtest\x1b[23m end.' not in out:
        if select.select([fd], [], [], .1)[0]:
            out.extend(os.read(fd, 65536))
    assert b'\x1b[16;15H\x1b[48;2;255;182;215m   \x1b[38;2;255;255;255mA' in out, 'typewriter text is not on the first text row'
    assert b'\x1b[3mt\x1b[23m' in out, 'partial italic text did not type'
    assert b'\x1b[3mtest\x1b[23m end.' in out, 'completed italic text missing'
    assert b'\x1b[48;2;255;182;215m ' in out, 'pink typewriter background missing'
    assert '│'.encode() not in out, 'typewriter drew an old border'
    os.write(fd, b'q')
    _, status = os.waitpid(pid, 0)
    pid = 0
    assert os.waitstatus_to_exitcode(status) == 0
    print('Typewriter italic spans passed')
finally:
    if pid:
        try: os.kill(pid, 9); os.waitpid(pid, 0)
        except ProcessLookupError: pass
PY
