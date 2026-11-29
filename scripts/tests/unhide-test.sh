#!/usr/bin/env bash
# Check every animation frame when one hidden character returns while another
# remains hidden, using the real hide/unhide/tween state machinery.
set -uo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 - "$root/scripts/scene.sh" "$tmp/functions" <<'PY'
import sys
s = open(sys.argv[1]).read()
with open(sys.argv[2], 'w') as f:
    for start, end in [('tween() {', 'on_screen() {'),
                       ('v_hide() {', '# _speaker NAME')]:
        f.write(s[s.index(start):s.index(end, s.index(start))])
PY
source "$tmp/functions"
FASTFORWARD=0 FRAMES=4 MOVE_MS=0 APPEAR_MS=0 SPEAK_IDLE=0.94 WHO_SPEAKS=""
declare -A A_VAR=([natsuki]=n [monika]=m [yuri]=y)
declare -A A_ALPHA=([natsuki]=1 [monika]=0 [yuri]=1)
declare -A A_POS=([natsuki]=0.1 [monika]=0.7 [yuri]=0.4)
declare -A A_SCALE=([natsuki]=1 [monika]=1 [yuri]=1)
declare -A S_ALPHA=() S_POS=() S_SCALE=() T_ALPHA=() T_POS=() T_SCALE=()
declare -A HIDDEN=([monika]=1) RS_ALPHA=() RS_POS=() RS_SCALE=() RS_VAR=() RS_HIDDEN=()
ddlc_character_of() { printf '%s' "$1"; }
_now() { NOW=0; }
_sleep_until() { :; }
phase=hide
draw() {
    if [[ $phase == unhide ]]; then
        printf '%s %s %s\n' "${A_ALPHA[natsuki]}" "${A_ALPHA[monika]}" "${A_ALPHA[yuri]}" >> "$tmp/frames"
    fi
}
v_hide natsuki
phase=unhide
v_unhide monika
python3 - "$tmp/frames" <<'PY' || exit 1
import sys
frames = [list(map(float, line.split())) for line in open(sys.argv[1])]
assert len(frames) == 4, frames
assert all(n == 0 and y == 1 for n, m, y in frames), frames
assert 0 < frames[0][1] < frames[-1][1] == 1, frames
print('Unhiding Monika never flashes hidden Natsuki in any animation frame')
PY
# Unhiding an unknown name must not animate or resurrect any other character.
: > "$tmp/frames"
v_unhide nobody
[[ ! -s "$tmp/frames" ]] || { echo 'FAIL: unknown character triggered an animation' >&2; exit 1; }
# Replay must retain the hidden actor while restoring the selected one.
FASTFORWARD=1
HIDDEN[monika]=1 T_ALPHA[monika]=0 A_ALPHA[monika]=0
v_unhide monika
[[ ${RS_ALPHA[monika]} == 1 && -z ${RS_HIDDEN[monika]:-} && ${RS_ALPHA[natsuki]} == 0 && -n ${RS_HIDDEN[natsuki]:-} ]] || { echo 'FAIL: replay state' >&2; exit 1; }
echo 'Unknown actor and save replay passed'
