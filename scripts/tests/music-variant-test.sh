#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/music/variants/sayori" "$tmp/fs/game/saves"
ln -s "$root/scripts/tests/stub-mpv" "$tmp/bin/mpv"
touch "$tmp/music/1.04 Normal.ogg" "$tmp/music/variants/sayori/1.04 Sayori.ogg"
export PATH="$tmp/bin:$PATH" DDLC_FS_DIR="$tmp/fs" DDLC_MUSIC_DIR="$tmp/music" DDLC_MUSIC_FADE=20 DDLC_MUSIC_STEPS=2 STUB_MPV_LOG="$tmp/mpv.log"
printf 'playmusic 1.04 variant sayori\ncontinuemusic\nnext %s/next.txt\n' "$tmp" > "$tmp/start.txt"
printf 'playmusic 1.04 variant sayori\ntext Finished\n' > "$tmp/next.txt"
"$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 "$tmp/start.txt" >/dev/null
[[ $(grep -c '^PLAYING 1.04 Sayori' "$STUB_MPV_LOG") == 1 ]]
[[ $(grep -c '^START ' "$STUB_MPV_LOG") == 1 ]]
: > "$STUB_MPV_LOG"
printf 'scene=%s\nline=2\nname=MC\nmusic=1.04 variant sayori\n' "$tmp/next.txt" > "$tmp/fs/game/saves/save-slot-1.txt"
"$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 --from-line 2 --save-slot 1 "$tmp/next.txt" >/dev/null
[[ $(grep -c '^PLAYING 1.04 Sayori' "$STUB_MPV_LOG") == 1 ]]
# The poem temporarily changes variants, and returns to silence when no music
# was playing. A matching already-playing variant is not needlessly restarted.
: > "$STUB_MPV_LOG"
printf 'readpoem sayoripoem1.txt\ntext Done\n' > "$tmp/poem.txt"
"$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 "$tmp/poem.txt" >/dev/null
[[ $(grep -c '^PLAYING 1.04 Sayori' "$STUB_MPV_LOG") == 1 ]]
grep -q '^STOP$' "$STUB_MPV_LOG"
: > "$STUB_MPV_LOG"
printf 'playmusic 1.04 variant sayori\nreadpoem sayoripoem1.txt\ntext Done\n' > "$tmp/poem.txt"
"$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 "$tmp/poem.txt" >/dev/null
[[ $(grep -c '^PLAYING 1.04 Sayori' "$STUB_MPV_LOG") == 1 ]]
echo 'Variant identity survives handoff and save; poem restores silence and respects same track' 
