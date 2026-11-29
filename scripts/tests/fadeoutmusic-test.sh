#!/usr/bin/env bash
# Exercise the scene verb with a real music module and the strict mpv stub.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
ln -s "$root/scripts/tests/stub-mpv" "$tmp/bin/mpv"
export PATH="$tmp/bin:$PATH" STUB_MPV_LOG="$tmp/mpv.log" DDLC_FS_DIR="$tmp/fs"
export DDLC_MUSIC_STEPS=4 DDLC_TYPE_MS=0
cat > "$tmp/scene.txt" <<'SCENE'
playmusic 1.01
fadeoutmusic 80
playmusic 1.01
stopmusic
SCENE
"$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 "$tmp/scene.txt" > /dev/null
python3 - "$STUB_MPV_LOG" <<'PY'
import sys
lines = open(sys.argv[1]).read().splitlines()
plays = [i for i, line in enumerate(lines) if line.startswith('PLAYING 1.01')]
stops = [i for i, line in enumerate(lines) if line == 'STOP']
assert len(plays) == 2 and len(stops) == 2, lines
assert plays[0] < stops[0] < plays[1] < stops[1], lines
fading = lines[plays[0] + 1:stops[0]]
assert 'SET volume=0' in fading and any(line in fading for line in ('SET volume=75', 'SET volume=50', 'SET volume=25')), lines
assert not any(line.startswith('SET volume=') for line in lines[plays[1] + 1:stops[1]]), lines
print('fadeoutmusic ramps to silence, stops, and permits replay; stopmusic stays abrupt')
PY
# Bad durations should be reported rather than evaluated as shell arithmetic.
printf 'fadeoutmusic nope\n' > "$tmp/invalid.txt"
if "$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 "$tmp/invalid.txt" > /dev/null 2> "$tmp/error"; then
    echo 'FAIL: invalid duration accepted' >&2; exit 1
fi
grep -q 'fadeoutmusic wants a duration' "$tmp/error"
# No playing track, and a replayed fade while loading, both complete without a wait.
printf 'fadeoutmusic 5000\ntext Done\n' > "$tmp/empty.txt"
timeout 3 "$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 "$tmp/empty.txt" > /dev/null
printf 'playmusic 1.01\nfadeoutmusic 5000\ntext Done\n' > "$tmp/replay.txt"
timeout 3 "$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 --from-line 3 "$tmp/replay.txt" > /dev/null
echo 'Invalid duration, silent fade and replay passed'
