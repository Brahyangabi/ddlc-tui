#!/usr/bin/env bash
# music-test.sh -- check the audio against a strict stand-in for mpv.
#
# Two audio bugs shipped that a permissive stub had blessed: one where a command
# real mpv would have refused was reported as success, and one where an option
# did not exist and real mpv exited at startup.  Neither is visible without a
# player, so this runs the real music.sh against scripts/tests/stub-mpv, which
# rejects unknown options and models the playlist rule append-play depends on.
#
# It cannot tell you whether sound comes out of the speakers.  It can tell you
# that the commands are legal and that the music survives a sound effect, which
# is what both bugs were.
#
#   scripts/tests/music-test.sh
set -uo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DDLC_ROOT=$(cd -- "$here/../.." && pwd)
export DDLC_ROOT

pass=0 fail=0
ok()   { printf '  ok    %s\n' "$1"; pass=$((pass+1)); }
bad()  { printf '  FAIL  %s\n' "$1"; fail=$((fail+1)); }
check(){ if [[ $1 == "$2" ]]; then ok "$3"; else bad "$3 (got '$1', want '$2')"; fi; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/ddlc-music-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# a private PATH: stub-mpv under the name mpv, and nothing else that matters
mkdir -p "$tmp/bin"
ln -s "$here/stub-mpv" "$tmp/bin/mpv"
export PATH="$tmp/bin:$PATH"
export STUB_MPV_LOG="$tmp/mpv.log"
export DDLC_MUSIC_FADE=100      # keep the fade short; the shape matters, not the length

printf '=== the player accepts the command lines\n'
# every option music.sh passes must be a real mpv option, or mpv exits at
# startup and the silence is indistinguishable from "no sound card"
"$tmp/bin/mpv" --no-video --no-terminal --really-quiet --audio-display=no \
    --input-terminal=no --volume=100 -- /dev/null >/dev/null 2>&1
check "$?" 0 "a one-shot cue's options are accepted"

"$tmp/bin/mpv" --no-video --no-terminal --really-quiet --audio-display=no \
    --no-input --volume=100 -- /dev/null >/dev/null 2>&1
[[ $? -ne 0 ]] && ok "the stub rejects --no-input, as mpv does" \
               || bad "the stub accepts a nonexistent option"

printf '\n=== music and cues\n'
rm -f "$STUB_MPV_LOG"
(
    . "$DDLC_ROOT/scripts/lib/music.sh"
    music_start
    music_play 1.01
    for i in 1 2 3; do music_sfx select1; sleep 0.1; done
    sleep 0.2
    music_sfx_quit
    music_quit
) >/dev/null 2>&1

cues=$(grep -c '^ONESHOT ' "$STUB_MPV_LOG" 2>/dev/null); cues=${cues:-0}
check "$cues" 3 "three cues, three sounds played"

disturbed=$(grep -cE '^STOP$|^REMOVED|^MOVE' "$STUB_MPV_LOG" 2>/dev/null); disturbed=${disturbed:-0}
check "$disturbed" 0 "no cue touches the music playlist"

last=$(grep '^PLAYING ' "$STUB_MPV_LOG" 2>/dev/null | tail -1)
case $last in
    *1.01*) ok "the music was still playing at the end" ;;
    *)      bad "the music was not playing at the end ($last)" ;;
esac

printf '\n=== fades\n'
rm -f "$STUB_MPV_LOG"
(
    . "$DDLC_ROOT/scripts/lib/music.sh"
    music_start
    music_play 1.01
    music_play 1.02          # must fade 1.01 out, then load 1.02
    music_quit
) >/dev/null 2>&1

vols=$(grep -c '^SET volume=0$' "$STUB_MPV_LOG" 2>/dev/null); vols=${vols:-0}
[[ ${vols:-0} -ge 1 ]] && ok "changing track fades the old one to silence" \
                       || bad "a track change did not reach volume 0"
loaded=$(grep '^PLAYING ' "$STUB_MPV_LOG" 2>/dev/null | tail -1)
case $loaded in
    *1.02*) ok "the new track is the one playing" ;;
    *)      bad "the new track did not take over ($loaded)" ;;
esac

printf '\n=== graceful without a player\n'
rm -f "$STUB_MPV_LOG"
out=$(PATH=/usr/bin:/bin SND_MPV="" SND_MPV_CHECKED=0 \
      bash -c '. "$0/scripts/lib/music.sh"; music_sfx select1; music_play 1.01; music_stop; music_quit; echo reached-end' \
      "$DDLC_ROOT" 2>&1)
case $out in
    *reached-end*) ok "no mpv installed: everything returns quietly" ;;
    *)             bad "no mpv installed: something bailed early ($out)" ;;
esac

printf '\n%d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
