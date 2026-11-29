#!/usr/bin/env bash
# Real intrusion/exit functions with deterministic rendering stubs.
set -uo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 - "$root/scripts/scene.sh" "$tmp/functions" <<'PY'
import sys
s = open(sys.argv[1]).read()
start = s.index('_intrude_make_room() {')
end = s.index('# Slide one character slightly left', start)
open(sys.argv[2], 'w').write(s[start:end])
PY
source "$tmp/functions"
COLS=200 MOVE_MS=1 SPEAK_IDLE=1
FASTFORWARD=0
declare -A A_VAR=() A_POS=() A_ALPHA=() A_SCALE=() HIDDEN=() PENDING_POSE=()
declare -A S_POS=() S_ALPHA=() S_SCALE=() T_POS=() T_ALPHA=() T_SCALE=()
declare -A INTRUDE_DELTA=() ENTER_SIDE=() ENTER_POS=() RS_HIDDEN=()
ddlc_resolve_sprite() { REPLY=$1; }
sprite_width() { echo 20; }
on_screen() { [[ -n ${A_VAR[$1]:-} && ${T_ALPHA[$1]:-0} != 0 ]]; }
_edge_pos() { [[ $1 == left ]] && echo -0.2 || echo 1.1; }
_settle_pos() {
    # Landing must be chosen against the already-shifted cast.
    [[ ${_SETTLE_TARGET:-0} == 1 ]] || exit 3
    printf '0.08\n'
}
snapshot() {
    local n
    for n in "${!A_ALPHA[@]}"; do
        S_POS[$n]=${A_POS[$n]}; T_POS[$n]=${A_POS[$n]}
        S_ALPHA[$n]=${A_ALPHA[$n]}; T_ALPHA[$n]=${A_ALPHA[$n]}
        S_SCALE[$n]=${A_SCALE[$n]}; T_SCALE[$n]=${A_SCALE[$n]}
    done
}
tween() {
    local n
    for n in "${!A_ALPHA[@]}"; do
        A_POS[$n]=${T_POS[$n]}; A_ALPHA[$n]=${T_ALPHA[$n]}; A_SCALE[$n]=${T_SCALE[$n]}
    done
}
die() { echo "$*" >&2; exit 1; }
assertpos() { awk -v a="$1" -v b="$2" 'BEGIN{d=a-b; exit !(d<0.00001 && d> -0.00001)}' || { echo "FAIL: $1 != $2" >&2; exit 1; }; }
set_actor() { A_VAR[$1]=$1; A_POS[$1]=$2; A_ALPHA[$1]=1; A_SCALE[$1]=1; T_ALPHA[$1]=1; }
set_actor natsuki 0.30
set_actor yuri 0.80
set_actor monika 0.50
HIDDEN[monika]=1 A_ALPHA[monika]=0 T_ALPHA[monika]=0
v_intrude sayori left
assertpos "${A_POS[natsuki]}" 0.32
assertpos "${A_POS[yuri]}" 0.82
assertpos "${A_POS[monika]}" 0.50
v_stopintrude sayori
assertpos "${A_POS[natsuki]}" 0.30
assertpos "${A_POS[yuri]}" 0.80
# Entering from the right moves the others left and restores on exit.
v_intrude sayori right
assertpos "${A_POS[natsuki]}" 0.28
assertpos "${A_POS[yuri]}" 0.78
v_stopintrude sayori
assertpos "${A_POS[natsuki]}" 0.30
assertpos "${A_POS[yuri]}" 0.80
# A previously hidden character may intrude and then leave normally.
v_intrude monika left
[[ -z ${HIDDEN[monika]:-} ]] || { echo 'FAIL: intruder remained hidden' >&2; exit 1; }
v_stopintrude monika
[[ -z ${A_VAR[monika]:-} ]] || { echo 'FAIL: intruder did not leave' >&2; exit 1; }
assertpos "${A_POS[natsuki]}" 0.30
# stopintrude must also restore the cast if the intruder was hidden first.
v_intrude sayori left
HIDDEN[sayori]=1 A_ALPHA[sayori]=0 T_ALPHA[sayori]=0
v_stopintrude sayori
assertpos "${A_POS[natsuki]}" 0.30
assertpos "${A_POS[yuri]}" 0.80
# Independent offsets survive nested intrusions stopped in either order.
unset 'A_VAR[sayori]' 'A_ALPHA[sayori]' 'A_POS[sayori]' 'A_SCALE[sayori]' 'HIDDEN[sayori]'
v_intrude sayori left
v_intrude other right
assertpos "${A_POS[natsuki]}" 0.30
v_stopintrude sayori
assertpos "${A_POS[natsuki]}" 0.28
v_stopintrude other
assertpos "${A_POS[natsuki]}" 0.30
echo 'Intrusions shift and restore visible actors, including hidden exits and nested intruders'
