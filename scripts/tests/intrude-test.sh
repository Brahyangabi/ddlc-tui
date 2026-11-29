#!/usr/bin/env bash
# Test intrusion landing hints and real placement/collision calculations.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 - "$root/scripts/scene.sh" "$tmp/functions.sh" <<'PY'
import sys
s = open(sys.argv[1]).read()
with open(sys.argv[2], 'w') as f:
    f.write(s[s.index('_cols_of() {'):s.index('# ---- packing')])
    f.write(s[s.index('_settle_pos() {'):s.index('# enter: slide')])
    f.write(s[s.index('v_intrude() {'):s.index('# stopintrude:')])
PY
# Use the real settlement logic while observing the position passed to enter.
source "$tmp/functions.sh"
COLS=197 FASTFORWARD=0
declare -A A_VAR=() A_ALPHA=() HIDDEN=()
v_enter() { _settle_pos "$1" "$POS_HINT" "$2" 30; }
left=$(v_intrude sayori)
read -r first last <<< "$(_cols_of "$left" 30)"
[[ $first -ge 15 && $first -le 17 && $last -lt $COLS ]] || { echo "FAIL left landing: $first $last"; exit 1; }
right=$(v_intrude sayori right)
read -r first last <<< "$(_cols_of "$right" 30)"
[[ $last -eq 196 ]] || { echo "FAIL right landing: $first $last"; exit 1; }
explicit=$(POS_HINT=0.3 v_intrude sayori)
read -r first last <<< "$(_cols_of "$explicit" 30)"
[[ $first -eq 60 ]] || { echo "FAIL explicit hint: $first"; exit 1; }
# If that spot is occupied, the same collision rules still find a free one.
A_VAR[other]=dummy A_ALPHA[other]=1
_sprite_cells() { printf '16 45\n'; }
occupied=$(v_intrude sayori)
read -r first last <<< "$(_cols_of "$occupied" 30)"
(( first > 45 || last < 16 )) || { echo "FAIL overlap: $first $last"; exit 1; }
echo 'Intrusions land farther inward and retain fitting, collision and explicit hints'
