#!/usr/bin/env bash
# Exercise real scene execs against a socket-capable mpv stand-in.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
ln -s "$root/scripts/tests/stub-mpv" "$tmp/bin/mpv"
export PATH="$tmp/bin:$PATH" DDLC_FS_DIR="$tmp/fs" DDLC_TYPE_MS=0
export DDLC_MUSIC_FADE=40 DDLC_MUSIC_STEPS=4 STUB_MPV_LOG="$tmp/mpv.log"
run_scene() { "$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 "$1" > /dev/null; }
# Two opted-in transitions followed by a same-track play must keep one player
# and one continuous load. End-of-game cleanup still terminates that player.
printf 'playmusic 1.01\ncontinuemusic\nnext %s/b.txt\n' "$tmp" > "$tmp/a.txt"
printf 'playmusic 1.01\ncontinuemusic\nnext %s/c.txt\n' "$tmp" > "$tmp/b.txt"
printf 'playmusic 1.01\ntext Done\n' > "$tmp/c.txt"
run_scene "$tmp/a.txt"
python3 - "$STUB_MPV_LOG" <<'PY'
import os, re, sys
lines = open(sys.argv[1]).read().splitlines()
starts = [x for x in lines if x.startswith('START ')]
plays = [x for x in lines if x.startswith('PLAYING ')]
assert len(starts) == 1 and len(plays) == 1, lines
assert not any(x == 'STOP' or x == 'SET volume=0' for x in lines), lines
assert 'QUIT' in lines, lines
pid = int(re.search(r'pid=(\d+)', starts[0]).group(1))
try: os.kill(pid, 0)
except ProcessLookupError: pass
else: raise AssertionError(f'player {pid} still alive after final scene')
print('Consecutive handoffs keep one uninterrupted player and clean it up')
PY
# No directive: the existing behavior still stops the player at the handoff.
: > "$STUB_MPV_LOG"
printf 'playmusic 1.01\nnext %s/c.txt\n' "$tmp" > "$tmp/a.txt"
run_scene "$tmp/a.txt"
[[ $(grep -c '^START ' "$STUB_MPV_LOG") == 2 && $(grep -c '^PLAYING ' "$STUB_MPV_LOG") == 2 ]] || { echo 'FAIL: normal handoff changed' >&2; cat "$STUB_MPV_LOG" >&2; exit 1; }
# Changing the track in the next scene uses the inherited player and normal fade.
: > "$STUB_MPV_LOG"
printf 'playmusic 1.01\ncontinuemusic\nnext %s/b.txt\n' "$tmp" > "$tmp/a.txt"
printf 'playmusic 1.02\ntext Done\n' > "$tmp/b.txt"
run_scene "$tmp/a.txt"
[[ $(grep -c '^START ' "$STUB_MPV_LOG") == 1 && $(grep -c '^PLAYING ' "$STUB_MPV_LOG") == 2 ]] && grep -q '^SET volume=0$' "$STUB_MPV_LOG" || { echo 'FAIL: track change after handoff' >&2; cat "$STUB_MPV_LOG" >&2; exit 1; }
# A directive with silence or without a subsequent next is harmless.
: > "$STUB_MPV_LOG"
printf 'continuemusic\nnext %s/silent.txt\n' "$tmp" > "$tmp/a.txt"
printf 'text Quiet\n' > "$tmp/silent.txt"
run_scene "$tmp/a.txt"
[[ ! -s "$STUB_MPV_LOG" ]] || { echo 'FAIL: silence started a player' >&2; exit 1; }
printf 'playmusic 1.01\ncontinuemusic\ntext Done\n' > "$tmp/a.txt"
run_scene "$tmp/a.txt"
grep -q '^QUIT$' "$STUB_MPV_LOG" || { echo 'FAIL: no-next cleanup' >&2; exit 1; }
# A save made in a scene that inherited music has no local playmusic command.
# Loading it must nevertheless restore the track recorded in the save.
: > "$STUB_MPV_LOG"
mkdir -p "$DDLC_FS_DIR/game/saves"
printf 'scene=%s\nline=2\nname=MC\nmusic=1.01\n' "$tmp/b.txt" > "$DDLC_FS_DIR/game/saves/save-slot-1.txt"
printf 'text Earlier\ntext Saved\n' > "$tmp/b.txt"
"$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 --from-line 2 --save-slot 1 "$tmp/b.txt" > /dev/null
[[ $(grep -c '^PLAYING 1.01' "$STUB_MPV_LOG") == 1 ]] || { echo 'FAIL: saved inherited music was not restored' >&2; cat "$STUB_MPV_LOG" >&2; exit 1; }
grep -q '^QUIT$' "$STUB_MPV_LOG" || { echo 'FAIL: loaded player was not cleaned up' >&2; exit 1; }
echo 'Normal transitions, new tracks, silent/no-next cleanup and save restore passed'
