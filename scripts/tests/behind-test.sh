#!/usr/bin/env bash
# Exercise real depth ordering, staging and cast packing without terminal art.
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
python3 - "$root/scripts/scene.sh" "$tmp/functions" <<'PY'
import sys
s = open(sys.argv[1]).read()
with open(sys.argv[2], 'w') as f:
    for start, end in [('_layer_order() {', '# ---- packing'),
                       ('ddlc_pack() {', '# ---- where does a character stop'),
                       ('v_behind() {', '# <mc> stands for')]:
        f.write(s[s.index(start):s.index(end, s.index(start))])
PY
source "$tmp/functions"
COLS=200 FASTFORWARD=0 MOVE_MS=100
declare -A A_VAR=([sayori]=sayori [natsuki]=natsuki) A_POS=([sayori]=0.7 [natsuki]=0.4)
declare -A A_ALPHA=([sayori]=1 [natsuki]=1) T_POS=() BEHIND=()
warn() { echo "$*" >> "$tmp/warnings"; }
ddlc_character_of() { printf '%s' "$1"; }
sprite_width() { echo 40; }
on_screen() { [[ ${A_ALPHA[$1]:-0} != 0 ]]; }
snapshot() { :; }
tween() { A_POS[sayori]=${T_POS[sayori]}; }
[[ $(_layer_order | tr '\n' ' ') == 'natsuki sayori ' ]]
v_behind sayori natsuki
[[ ${BEHIND[sayori]} == natsuki ]]
[[ $(_layer_order | tr '\n' ' ') == 'sayori natsuki ' ]]
awk -v a="${A_POS[sayori]}" -v b="${A_POS[natsuki]}" 'BEGIN { exit !(a < b && (b - a) * 200 > 1.9 && (b - a) * 200 < 2.1) }'
# Depth remains correct even while Sayori is still to the right during the slide.
A_POS[sayori]=0.7
[[ $(_layer_order | tr '\n' ' ') == 'sayori natsuki ' ]]
# Cycles and missing actors warn instead of crashing or changing the order.
v_behind natsuki sayori
[[ -z ${BEHIND[natsuki]:-} ]]
A_ALPHA[sayori]=0
v_behind sayori natsuki
grep -q 'cyclic' "$tmp/warnings"
grep -q 'must be visible' "$tmp/warnings"
# The pair is spread two cells further each way when there is room.
read -r a b <<< "$(ddlc_pack 60 60)"
awk -v a="$a" -v b="$b" 'BEGIN { exit !(a * 200 == 35 && b * 200 == 103) }'
# Tight stages still keep both left edges within the screen.
COLS=100
read -r a b <<< "$(ddlc_pack 60 60)"
awk -v a="$a" -v b="$b" 'BEGIN { exit !(a >= 0 && b >= 0 && b * 100 + 60 <= 99.01) }'
# Exercise the actual scene parser and save replay, including an intruder.
cat > "$tmp/scene.txt" <<'SCENE'
cast natsuki
intrude sayori
sayori behind natsuki
text Hello
hide sayori
stopintrude sayori
SCENE
for line in 0 4; do
    DDLC_FS_DIR="$tmp/fs" "$root/scripts/scene.sh" --no-wait --cols 197 --rows 55 \
        --frames 1 --move-ms 0 --appear-ms 0 --from-line "$line" "$tmp/scene.txt" > /dev/null 2> "$tmp/error"
    if [[ -s $tmp/error ]]; then cat "$tmp/error" >&2; exit 1; fi
done
echo 'Behind positioning, depth order, invalid targets, spacing and replay passed'
