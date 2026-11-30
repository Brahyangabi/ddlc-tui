#!/usr/bin/env bash
# Replay the real clubroom scene through both Sayori intrusions.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export DDLC_FS_DIR="$tmp/fs" DDLC_MUSIC_FADE=0
# Keep the actual scene and line numbers intact but omit its next-scene handoff.
sed '$d' "$root/scripts/scenes/second-scene-act1.txt" > "$tmp/clubroom.txt"
line=$(grep -n 'sayori pose ori17: Yaay~' "$tmp/clubroom.txt" | cut -d: -f1)
"$root/scripts/scene.sh" --no-wait --cols 80 --rows 24 --frames 1 --move-ms 0 --appear-ms 0 --from-line "$line" "$tmp/clubroom.txt" > "$tmp/out" 2> "$tmp/err"
grep -q 'Yaay~' "$tmp/out" || { echo 'FAIL: saved dialogue missing' >&2; exit 1; }
if grep -q 'already on screen' "$tmp/err"; then cat "$tmp/err" >&2; exit 1; fi
# Out-of-range old saves must be diagnosed rather than silently fast-forwarding
# through the entire file and launching its successor at the wrong point.
if "$root/scripts/scene.sh" --no-wait --from-line 541 "$tmp/clubroom.txt" > /dev/null 2> "$tmp/err"; then
    echo 'FAIL: invalid saved line accepted' >&2; exit 1
fi
grep -q 'saved line 541 is beyond the end' "$tmp/err"
echo 'Clubroom replay and outdated save-line diagnosis passed'
