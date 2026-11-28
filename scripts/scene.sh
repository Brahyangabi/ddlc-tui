#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# scene.sh -- run a DDLC scene script in the terminal.
#
#   scripts/scene.sh scripts/scenes/act1.txt
#   scripts/scene.sh --verbs              # what a scene file can say
#
# Design: the screen is a *state* -- a background plus a set of characters,
# each with a position, a scale and an alpha.  Every directive either changes
# that state (and the runtime animates the difference) or is a named action for
# something a state change cannot express.  Nothing here knows about any
# particular scene, character or line of dialogue, which is the point.
#
#   bg clubroom
#   cast natsuki yuri          # auto-laid-out: DDLC puts a pair left and right
#   natsuki: Hey! What's your problem?
#   cast yuri natsuki          # they swap sides -- both slide
#   intrude monika left        # in from off-screen left, beat, back out
#   leave natsuki
# ---------------------------------------------------------------------------
set -uo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DDLC_ROOT=$(cd -- "$here/.." && pwd)
export DDLC_ROOT
. "$here/lib/sprites.sh"
. "$here/lib/stage.sh"

ESC=$'\e'
die() { printf 'scene.sh: %s\n' "$1" >&2; exit "${2:-1}"; }

# ---- options ---------------------------------------------------------------
SCENE=""
FPS=60
FRAMES=6
MOVE_MS=240
APPEAR_MS=160
COLS=0
ROWS=0
while (($#)); do
    case $1 in
        --verbs) VERBS=1; shift ;;
        --fps) FPS=${2?}; shift 2 ;;
        --frames) FRAMES=${2?}; shift 2 ;;
        --move-ms) MOVE_MS=${2?}; shift 2 ;;
        --appear-ms) APPEAR_MS=${2?}; shift 2 ;;
        --cols) COLS=${2?}; shift 2 ;;
        --rows) ROWS=${2?}; shift 2 ;;
        -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option: $1" ;;
        *) SCENE=$1; shift ;;
    esac
done

if [[ -n ${VERBS:-} ]]; then
    cat <<'EOF'
scene.sh vocabulary -- a scene file is one directive per line
(# starts a comment, blank lines are ignored)

  bg NAME                 background, or `bg none`
  cast CHAR ...           who is on screen, left to right.  Positions follow
                          the count, the way DDLC does it:
                            1 -> centre   2 -> left, right
                            3 -> left, centre, right   4 -> spread
                          Characters already on screen slide to their new
                          spot; new ones fade in; dropped ones fade out.
  place CHAR POS          pin one character down: 1..4 slot, or
                          farleft/left/midleft/center/midright/right/farright,
                          or a 0..1 fraction of the screen
  appear CHAR [POS]       fade in where she is (or at POS)
  leave CHAR              fade out where she is
  enter CHAR SIDE         slide in from the edge (left/right), then stand
  exit CHAR SIDE          slide out to the edge
  enter CHAR SIDE         slide in from an edge (left/right) to the nearest
                          spot where her whole body fits without overlapping
                          anyone; she leaves the way she came by default
  intrude CHAR SIDE       enter, hold a beat, exit -- DDLC's "peak in"
  stopintrude CHAR [SIDE] the exit half alone: she is already on screen from an
                          earlier enter, and now slides away.  Use this when
                          she has dialogue while she is there.
  move CHAR POS           slide to POS (same values as place)
  say CHAR: TEXT          dialogue
  text TEXT               narration
  pause MS                wait
  clear                   empty the screen (characters leave)
  allhide                 clear characters but keep the background
  scale CHAR N            draw CHAR at N times her art size (or N%).
                          Optional: without it every sprite is drawn 1:1, so
                          art exported at a bigger size looks bigger.
EOF
    exit 0
fi

[[ -n $SCENE ]] || die "no scene file given (try --verbs)"
[[ -r $SCENE ]] || die "cannot read scene: $SCENE"

# ---- terminal size ---------------------------------------------------------
if ((COLS == 0)); then
    COLS=$(tput cols 2>/dev/null || true)
    [[ $COLS =~ ^[0-9]+$ ]] && ((COLS > 0)) || COLS=${COLUMNS:-80}
fi
if ((ROWS == 0)); then
    ROWS=$(tput lines 2>/dev/null || true)
    [[ $ROWS =~ ^[0-9]+$ ]] && ((ROWS > 0)) || ROWS=${LINES:-24}
fi

# ---- the state -------------------------------------------------------------
# Keyed by character name: a character is on screen or she is not, and there is
# at most one of each.  A_POS is her *target* left-edge fraction, S_POS the
# value the current animation started from; the tween walks between them.
BG=""
declare -A A_VAR=() A_POS=() A_ALPHA=() A_SCALE=()
# art is not all drawn at the same size (sayori is 125 cells wide, natsuki 75),
# so a character can have a base scale that applies to every appearance.  Keyed
# by character name; a missing key means 1.
declare -A BASE_SCALE=() ENTER_SIDE=() ENTER_POS=()
declare -A S_POS=() S_ALPHA=() S_SCALE=()
declare -A T_POS=() T_ALPHA=() T_SCALE=()
SEAT=0            # bumped on every cast, so drawing order is stable

# ---- utf-8: a sprite's width in cells -------------------------------------
# bash counts bytes; the renderer needs cells.  Glyphs in these .ans files are
# 3-byte braille, so cells = bytes/3, computed once per variant.
declare -A WIDTH=() HEIGHT=()
# measure once per (file, scale) and remember it
# widths and heights are at scale 1; these apply the character's base scale
sprite_width() {   # sprite_width VARIANT [CHAR]
    local v=$1 c=${2:-}
    [[ -n ${WIDTH[$v]:-} ]] || _measure "$v"
    local sc=1
    [[ -n $c && -n ${BASE_SCALE[$c]:-} ]] && sc=${BASE_SCALE[$c]}
    awk -v w="${WIDTH[$v]}" -v s="$sc" 'BEGIN{printf "%d\n", w * s + 0.5}'
}
sprite_height() {
    local v=$1 c=${2:-}
    [[ -n ${HEIGHT[$v]:-} ]] || _measure "$v"
    local sc=1
    [[ -n $c && -n ${BASE_SCALE[$c]:-} ]] && sc=${BASE_SCALE[$c]}
    awk -v h="${HEIGHT[$v]}" -v s="$sc" 'BEGIN{printf "%d\n", h * s + 0.5}'
}
_measure() {
    local wh
    wh=$(LC_ALL=C awk -f "$here/lib/measure.awk" "$1")
    WIDTH[$1]=${wh%% *}
    HEIGHT[$1]=${wh##* }
}

# ---- drawing ---------------------------------------------------------------
_plan=""

# Draw the current state.  The plan file lists the layers in draw order, and the
# renderer composites them into one frame -- one write per frame, like
# appear.sh, so a busy scene costs the same as a quiet one.
draw() {
    local f plan=$_plan name x y w
    : > "$plan"
    files=()
    if [[ -n $BG ]]; then
        files+=("$BG"); printf 'bg 1\n' >> "$plan"
    fi
    # left to right, so the rightmost character overlaps the one behind her
    local order
    order=$(for name in "${!A_ALPHA[@]}"; do
                [[ ${A_ALPHA[$name]%%%.*} != 0 || ${A_ALPHA[$name]} != 0 ]] || continue
                printf '%s %s\n' "${A_POS[$name]}" "$name"
            done | sort -n | awk '{print $2}')
    for name in $order; do
        local key=${A_VAR[$name]}
        w=$(sprite_width "$key" "$key")
        # A_POS is the fraction of the screen the sprite's LEFT edge sits at
        x=$(awk -v p="${A_POS[$name]}" -v c="$COLS" 'BEGIN{ printf "%d", p * c + 1 }')
        # and `place` with a negative or >1 value parks her off screen

        y=$((ROWS - $(sprite_height "$key" "$key")))
        files+=("${A_VAR[$name]}")
        # the pop-in animation scales on top of the character's base scale
        printf 'sp %d %s %s %s %s %s\n' "${#files[@]}" "$name" "$x" "$y" \
            "$(awk -v s="${A_SCALE[$name]}" -v b="${BASE_SCALE[$name]:-1}" \
                  'BEGIN{printf "%.4f", s * b}')" "${A_ALPHA[$name]}" >> "$plan"
    done
    (( ${#files[@]} )) || return 0
    LC_ALL=C awk -v PLAN="$plan" -v TCOLS="$COLS" -v TROWS="$ROWS" \
        -v HASKEY=1 -v KEYFLOOD=1 -v KEYR=0 -v KEYG=0 -v KEYB=0 \
        -f "$here/lib/render.awk" "$plan" "${files[@]}" |
        while IFS= read -r line; do
            [[ $line == $'\x1e' ]] && continue
            line=${line%$'\r'}
            # no newline: every row opens with its own cursor move, and a
            # written newline scrolls the screen (see appear.sh)
            printf '%s' "$line"
        done
}

# ---- timing ----------------------------------------------------------------
_now() { if [[ -n ${EPOCHREALTIME:-} ]]; then NOW=${EPOCHREALTIME/./}; else NOW=$(date +%s%6N); fi; }
_sleep_until() {
    local target=$1 left
    while :; do
        _now; left=$((target - NOW))
        ((left <= 0)) && return
        ((left > 1500)) && sleep 0.001
    done
}

# Animate every actor from S_* to T_*, drawing each step.  This is the only
# place that knows about time, so every verb is a matter of setting targets.
tween() {
    local dur=${1:-$MOVE_MS} n frames i t e name a p sc t0 step
    frames=$FRAMES
    ((frames > 0)) || frames=1
    t0=$(( dur / frames ))
    ((t0 > 0)) || t0=1
    _now; local start=$NOW
    for ((i = 1; i <= frames; i++)); do
        t=$(awk -v i="$i" -v n="$frames" 'BEGIN{printf "%.6f", i / n}')
        e=$(awk -v t="$t" 'BEGIN{printf "%.6f", 1 - (1 - t) * (1 - t)}')
        for name in "${!A_ALPHA[@]}"; do
            a=$(awk -v a="${S_ALPHA[$name]:-0}" -v b="${T_ALPHA[$name]:-0}" -v e="$e" \
                'BEGIN{printf "%.4f", a + (b - a) * e}')
            p=$(awk -v a="${S_POS[$name]:-0}" -v b="${T_POS[$name]:-0}" -v e="$e" \
                'BEGIN{printf "%.6f", a + (b - a) * e}')
            sc=$(awk -v a="${S_SCALE[$name]:-1}" -v b="${T_SCALE[$name]:-1}" -v e="$e" \
                'BEGIN{printf "%.4f", a + (b - a) * e}')
            A_ALPHA[$name]=$a; A_POS[$name]=$p; A_SCALE[$name]=$sc
        done
        draw
        (( i < frames )) && _sleep_until $((start + i * t0 * 1000 ))
    done
    # land exactly on the targets, then forget anyone who has finished leaving
    for name in "${!A_ALPHA[@]}"; do
        A_ALPHA[$name]=${T_ALPHA[$name]:-0}
        A_POS[$name]=${T_POS[$name]:-0}
        A_SCALE[$name]=${T_SCALE[$name]:-1}
        if awk -v a="${A_ALPHA[$name]}" 'BEGIN{exit !(a <= 0.001)}'; then
            unset 'A_VAR[$name]' 'A_POS[$name]' 'A_ALPHA[$name]' 'A_SCALE[$name]' \
                  'S_POS[$name]' 'S_ALPHA[$name]' 'S_SCALE[$name]' \
                  'T_POS[$name]' 'T_ALPHA[$name]' 'T_SCALE[$name]'
        fi
    done
}

# snapshot: everything starts where it is now
snapshot() {
    local name
    for name in "${!A_ALPHA[@]}"; do
        S_ALPHA[$name]=${A_ALPHA[$name]:-0}
        S_POS[$name]=${A_POS[$name]:-0}
        S_SCALE[$name]=${A_SCALE[$name]:-1}
        T_ALPHA[$name]=${A_ALPHA[$name]:-0}
        T_POS[$name]=${A_POS[$name]:-0}
        T_SCALE[$name]=${A_SCALE[$name]:-1}
    done
}

on_screen() { [[ -n ${A_VAR[$1]:-} && ${T_ALPHA[$1]:-0} != 0 ]]; }

# ---- added / removed choreography -----------------------------------------
# Positions for a cast come from the count, which is what DDLC does: a lone
# character stands centre, a pair stands left and right, three fill L/C/R.
layout_for() {   # layout_for N i -> position of the i-th of N
    local n=$1 i=$2
    case $n in
        1) printf '0.50\n' ;;
        2) if ((i == 0)); then printf '0.25\n'; else printf '0.75\n'; fi ;;
        3) case $i in 0) printf '0.18\n' ;; 1) printf '0.50\n' ;; *) printf '0.82\n' ;; esac ;;
        4) case $i in 0) printf '0.10\n' ;; 1) printf '0.37\n' ;; 2) printf '0.63\n' ;; *) printf '0.90\n' ;; esac ;;
        *) awk -v i="$i" -v n="$n" 'BEGIN{printf "%.4f\n", 0.06 + 0.88 * i / (n - 1)}' ;;
    esac
}

# ---- verbs -----------------------------------------------------------------
v_bg() {
    if [[ ${1:-} == none ]]; then BG=""; return 0; fi
    [[ -n ${1:-} ]] || die "bg wants a name"
    if ! ddlc_resolve_bg "$1"; then
        die "no such background: $1 (have: $(ddlc_backgrounds | tr '\n' ' ')bgs/  or none)"
    fi
    BG=$REPLY
    draw
}

v_cast() {
    local name i=0 n=${#@} pos
    (( n )) || { clear_cast; return 0; }
    snapshot
    # resolve every name first, so a typo does not half-change the scene
    local -A var=()
    for name in "$@"; do
        ddlc_resolve_sprite "$name" || {
            (( $? == 2 )) && die "'$name' is ambiguous: $(printf '%s ' $REPLY)"
            die "no such sprite: $name"
        }
        var[$name]=$REPLY
    done
    # how wide is everybody?  the layout needs the real widths, because these
    # sprites are large enough that "four even slots" often does not fit
    local -a widths=()
    for name in "$@"; do widths+=("$(sprite_width "${var[$name]}" "${var[$name]}")"); done
    local -a xs
    read -ra xs <<< "$(ddlc_pack "${widths[@]}")"

    i=0
    for name in "$@"; do
        pos=${xs[i]}
        T_POS[$name]=$pos
        T_ALPHA[$name]=1
        T_SCALE[$name]=1
        if ! on_screen "$name"; then
            S_ALPHA[$name]=0
            S_POS[$name]=$pos
            S_SCALE[$name]=0.94
            A_ALPHA[$name]=0
            A_POS[$name]=$pos
            A_SCALE[$name]=0.94
        fi
        A_VAR[$name]=${var[$name]}
        i=$((i + 1))
    done
    # anyone not in the new cast leaves
    for name in "${!A_VAR[@]}"; do
        if ! [[ " $* " == *" $name "* ]]; then
            T_ALPHA[$name]=0
            T_POS[$name]=${A_POS[$name]}
            T_SCALE[$name]=${A_SCALE[$name]}
        fi
    done
    tween "$APPEAR_MS"
}

clear_cast() {
    local name
    snapshot
    for name in "${!A_VAR[@]}"; do
        T_ALPHA[$name]=0
        T_POS[$name]=${A_POS[$name]}
        T_SCALE[$name]=${A_SCALE[$name]}
    done
    tween "$APPEAR_MS"
}

v_place() {
    local name=${1:-} pos=${2:-}
    [[ -n $name ]] || die "place wants a character"
    on_screen "$name" || die "place: '$name' is not on screen (use cast first)"
    [[ -n $pos ]] || die "place wants a position"
    local w
    w=$(sprite_width "${A_VAR[$name]}" "${A_VAR[$name]}")
    if [[ $pos =~ ^[1-4]$ ]]; then
        pos=${_DDLC_SLOT[$((pos - 1))]}
    elif [[ $pos =~ ^-?[0-9.]+$ ]]; then
        :   # a raw fraction: taken literally
    else
        ddlc_named_position "$pos" "$w" "$COLS" || die "place: unknown position '$pos'"
        pos=$REPLY
    fi
    snapshot
    T_POS[$name]=$pos
    T_ALPHA[$name]=1
    tween "$MOVE_MS"
}

v_move() { v_place "$@"; }

v_appear() {
    local name=${1:-} pos=${2:-}
    [[ -n $name ]] || die "appear wants a character"
    ddlc_resolve_sprite "$name" || die "no such sprite: $name"
    snapshot
    [[ -n $pos ]] && { T_POS[$name]=$(ddlc_named_position "$pos" 2>/dev/null || printf '%s\n' "$pos"); }
    T_ALPHA[$name]=1
    T_SCALE[$name]=1
    S_ALPHA[$name]=0; S_SCALE[$name]=0.94
    if [[ -z ${A_POS[$name]:-} ]]; then
        A_POS[$name]=${T_POS[$name]:-0.5}
        S_POS[$name]=${A_POS[$name]}
        T_POS[$name]=${A_POS[$name]}
    fi
    A_VAR[$name]=$REPLY
    A_ALPHA[$name]=0
    A_SCALE[$name]=0.94
    tween "$APPEAR_MS"
}

v_leave() {
    local name=${1:-}
    [[ -n $name ]] || die "leave wants a character"
    on_screen "$name" || return 0
    snapshot
    T_ALPHA[$name]=0
    T_POS[$name]=${A_POS[$name]}
    T_SCALE[$name]=${A_SCALE[$name]}
    tween "$APPEAR_MS"
}

# enter/exit/intrude: park off the edge, then slide in.  The offscreen position
# is one sprite width past the edge, so she is fully out of frame.
# Where to park a character so she is completely off screen.  The renderer
# places her by her left cell, and a position is the fraction of the screen her
# *centre* sits at, so "just off the left edge" is
#     centre = -(w/2 + 1) / COLS
# measured in cells against the sprite's real (scaled) width.  Anything further
# out only makes the slide longer.
_edge_pos() {   # _edge_pos SIDE CHAR -> fraction that puts her fully off screen
    local side=$1 name=$2 w
    w=$(sprite_width "${A_VAR[$name]}" "${A_VAR[$name]}")
    awk -v s="$side" -v w="$w" -v c="$COLS" 'BEGIN{
        c = (c > 0) ? c : 80
        if (s == "left") printf "%.6f\n", -(w + 2) / c
        else             printf "%.6f\n", 1 + 2 / c
    }'
}

# ---- collision --------------------------------------------------------------
# Two characters overlap when their drawn columns do.  These are the cells the
# renderer will actually paint, so "fits" means "does not overlap anyone else".
_sprite_cells() {   # _sprite_cells CHAR -> "first last" columns
    local name=$1 key w x
    key=${A_VAR[$name]}
    w=$(sprite_width "$key" "$key")
    x=$(awk -v p="${A_POS[$name]}" -v c="$COLS" 'BEGIN{ printf "%d", p * c + 1 }')
    printf '%s %s\n' "$x" $((x + w - 1))
}

_cols_of() {   # _cols_of POS WIDTH -> "first last"
    awk -v p="$1" -v w="$2" -v c="$COLS" 'BEGIN{
        x0 = int(p * c + 1); printf "%d %d\n", x0, x0 + w - 1 }'
}

_rects_overlap() {   # _rects_overlap a0 a1 b0 b1
    local a0=$1 a1=$2 b0=$3 b1=$4
    (( a0 <= b1 && b0 <= a1 ))
}

# Does a character of width WIDTH_at POS fit without touching anyone else and
# without running off the screen?
_fits_at() {   # _fits_at SKIP_NAME POS WIDTH
    local skip=$1 pos=$2 w=$3 name x0 x1 o0 o1
    read -r x0 x1 <<< "$(_cols_of "$pos" "$w")"
    (( x0 >= 1 && x1 <= COLS - 1 )) || return 1
    for name in "${!A_VAR[@]}"; do
        [[ $name == "$skip" ]] && continue
        [[ ${A_ALPHA[$name]:-0} == 0 ]] && continue
        read -r o0 o1 <<< "$(_sprite_cells "$name")"
        _rects_overlap "$x0" "$x1" "$o0" "$o1" && return 1
    done
    return 0
}

# ---- packing ---------------------------------------------------------------
# Positions are literal, so laying characters out means solving "where do these
# W1..Wn widths go" -- with art this wide the slots do not always fit.  Pack
# left to right and report where each one ends up; when they cannot all fit,
# they will overlap, and that is the scene's problem rather than something to
# silently paper over.
ddlc_pack() {   # ddlc_pack W1 W2 ... -> "x1 x2 ..." (fractions, left edges)
    local -a want=("$@") pos=() c=$COLS gap=2 total=0 i n=${#want[@]}
    for i in "${want[@]}"; do total=$((total + i)); done
    total=$((total + gap * (n - 1)))
    local spare=$(( (c - 1) - total ))
    (( spare < 0 )) && spare=0
    local cur=$(( spare / 2 ))
    for ((i = 0; i < n; i++)); do
        pos+=("$(awk -v x="$cur" -v c="$c" 'BEGIN{ printf "%.6f", x / c }')")
        cur=$(( cur + want[i] + gap ))
    done
    printf '%s\n' "${pos[*]}"
}

# ---- where does a character stop when she slides in? ------------------------
# Nearest spot to POS (packed against the side she came from) that shows her
# whole body and overlaps nobody.  Steps in single cells so a tight screen
# still finds the tightest gap that works.
_settle_pos() {   # _settle_pos CHAR POS FROM_SIDE WIDTH -> fraction
    local skip=$1 pos=$2 side=$3 w=$4 c=$COLS
    local dir i d p x0 x1 best bestcost cost name o0 o1
    [[ $side == left ]] && dir=-1 || dir=1

    # 1. nearest spot, in single cells, that shows her whole body and does not
    #    touch anybody.  Scanned starting towards the side she came from, so she
    #    stops as near that edge as she can instead of drifting to the middle.
    for (( i = 0; i <= c; i++ )); do
        for d in "$dir" "$(( -dir ))"; do
            p=$(awk -v p="$pos" -v i="$i" -v d="$d" -v c="$c" 'BEGIN{ printf "%.6f", p + d * i / c }')
            if _fits_at "$skip" "$p" "$w"; then printf '%s\n' "$p"; return 0; fi
        done
    done

    # 2. The screen is too full for her.  Overlapping a little beats overlapping
    #    a lot, so take the spot that covers the fewest existing cells, breaking
    #    ties towards the edge she came from.
    best=$pos; bestcost=-1
    for (( i = 0; i <= c; i++ )); do
        p=$(awk -v p="$pos" -v i="$i" -v d="$dir" -v c="$c" 'BEGIN{ printf "%.6f", p + d * i / c }')
        read -r x0 x1 <<< "$(_cols_of "$p" "$w")"
        cost=0
        for name in "${!A_VAR[@]}"; do
            [[ $name == "$skip" ]] && continue
            [[ ${A_ALPHA[$name]:-0} == 0 ]] && continue
            read -r o0 o1 <<< "$(_sprite_cells "$name")"
            # cells of overlap
            cost=$(( cost + (x1 < o1 ? x1 : o1) - (x0 > o0 ? x0 : o0) + 1 ))
        done
        # a spot that hangs off the screen is worse than one that does not
        (( x0 < 1 || x1 >= c )) && cost=$(( cost + 1000 ))
        if (( bestcost < 0 || cost < bestcost )); then best=$p; bestcost=$cost; fi
    done
    printf '%s\n' "$best"
}

# ---- added / removed choreography -----------------------------------------
# Positions for a cast come from the count, which is what DDLC does: a lone
# character stands centre, a pair stands left and right, three fill L/C/R.
layout_for() {   # layout_for N i -> position of the i-th of N
    local n=$1 i=$2
    case $n in
        1) printf '0.50\n' ;;
        2) if ((i == 0)); then printf '0.25\n'; else printf '0.75\n'; fi ;;
        3) case $i in 0) printf '0.18\n' ;; 1) printf '0.50\n' ;; *) printf '0.82\n' ;; esac ;;
        4) case $i in 0) printf '0.10\n' ;; 1) printf '0.37\n' ;; 2) printf '0.63\n' ;; *) printf '0.90\n' ;; esac ;;
        *) awk -v i="$i" -v n="$n" 'BEGIN{printf "%.4f\n", 0.06 + 0.88 * i / (n - 1)}' ;;
    esac
}

# ---- verbs -----------------------------------------------------------------
v_bg() {
    if [[ ${1:-} == none ]]; then BG=""; return 0; fi
    [[ -n ${1:-} ]] || die "bg wants a name"
    if ! ddlc_resolve_bg "$1"; then
        die "no such background: $1 (have: $(ddlc_backgrounds | tr '\n' ' ')bgs/  or none)"
    fi
    BG=$REPLY
    draw
}

v_cast() {
    local name i=0 n=${#@} pos
    (( n )) || { clear_cast; return 0; }
    snapshot
    # resolve every name first, so a typo does not half-change the scene
    local -A var=()
    for name in "$@"; do
        ddlc_resolve_sprite "$name" || {
            (( $? == 2 )) && die "'$name' is ambiguous: $(printf '%s ' $REPLY)"
            die "no such sprite: $name"
        }
        var[$name]=$REPLY
    done
    # how wide is everybody?  the layout needs the real widths, because these
    # sprites are large enough that "four even slots" often does not fit
    local -a widths=()
    for name in "$@"; do widths+=("$(sprite_width "${var[$name]}" "${var[$name]}")"); done
    local -a xs
    read -ra xs <<< "$(ddlc_pack "${widths[@]}")"

    i=0
    for name in "$@"; do
        pos=${xs[i]}
        T_POS[$name]=$pos
        T_ALPHA[$name]=1
        T_SCALE[$name]=1
        if ! on_screen "$name"; then
            S_ALPHA[$name]=0
            S_POS[$name]=$pos
            S_SCALE[$name]=0.94
            A_ALPHA[$name]=0
            A_POS[$name]=$pos
            A_SCALE[$name]=0.94
        fi
        A_VAR[$name]=${var[$name]}
        i=$((i + 1))
    done
    # anyone not in the new cast leaves
    for name in "${!A_VAR[@]}"; do
        if ! [[ " $* " == *" $name "* ]]; then
            T_ALPHA[$name]=0
            T_POS[$name]=${A_POS[$name]}
            T_SCALE[$name]=${A_SCALE[$name]}
        fi
    done
    tween "$APPEAR_MS"
}

clear_cast() {
    local name
    snapshot
    for name in "${!A_VAR[@]}"; do
        T_ALPHA[$name]=0
        T_POS[$name]=${A_POS[$name]}
        T_SCALE[$name]=${A_SCALE[$name]}
    done
    tween "$APPEAR_MS"
}

v_place() {
    local name=${1:-} pos=${2:-}
    [[ -n $name ]] || die "place wants a character"
    on_screen "$name" || die "place: '$name' is not on screen (use cast first)"
    [[ -n $pos ]] || die "place wants a position"
    local w
    w=$(sprite_width "${A_VAR[$name]}" "${A_VAR[$name]}")
    if [[ $pos =~ ^[1-4]$ ]]; then
        pos=${_DDLC_SLOT[$((pos - 1))]}
    elif [[ $pos =~ ^-?[0-9.]+$ ]]; then
        :   # a raw fraction: taken literally
    else
        ddlc_named_position "$pos" "$w" "$COLS" || die "place: unknown position '$pos'"
        pos=$REPLY
    fi
    snapshot
    T_POS[$name]=$pos
    T_ALPHA[$name]=1
    tween "$MOVE_MS"
}

v_move() { v_place "$@"; }

v_appear() {
    local name=${1:-} pos=${2:-}
    [[ -n $name ]] || die "appear wants a character"
    ddlc_resolve_sprite "$name" || die "no such sprite: $name"
    snapshot
    [[ -n $pos ]] && { T_POS[$name]=$(ddlc_named_position "$pos" 2>/dev/null || printf '%s\n' "$pos"); }
    T_ALPHA[$name]=1
    T_SCALE[$name]=1
    S_ALPHA[$name]=0; S_SCALE[$name]=0.94
    if [[ -z ${A_POS[$name]:-} ]]; then
        A_POS[$name]=${T_POS[$name]:-0.5}
        S_POS[$name]=${A_POS[$name]}
        T_POS[$name]=${A_POS[$name]}
    fi
    A_VAR[$name]=$REPLY
    A_ALPHA[$name]=0
    A_SCALE[$name]=0.94
    tween "$APPEAR_MS"
}

v_leave() {
    local name=${1:-}
    [[ -n $name ]] || die "leave wants a character"
    on_screen "$name" || return 0
    snapshot
    T_ALPHA[$name]=0
    T_POS[$name]=${A_POS[$name]}
    T_SCALE[$name]=${A_SCALE[$name]}
    tween "$APPEAR_MS"
}

# enter/exit/intrude: park off the edge, then slide in.  The offscreen position
# is one sprite width past the edge, so she is fully out of frame.
# Where to park a character so she is completely off screen.  The renderer
# places her by her left cell, and a position is the fraction of the screen her
# *centre* sits at, so "just off the left edge" is
#     centre = -(w/2 + 1) / COLS
# measured in cells against the sprite's real (scaled) width.  Anything further
# out only makes the slide longer.
_edge_pos() {   # _edge_pos SIDE CHAR -> fraction that puts her fully off screen
    local side=$1 name=$2 w
    w=$(sprite_width "${A_VAR[$name]}" "${A_VAR[$name]}")
    awk -v s="$side" -v w="$w" -v c="$COLS" 'BEGIN{
        c = (c > 0) ? c : 80
        if (s == "left") printf "%.6f\n", -(w + 2) / c
        else             printf "%.6f\n", 1 + 2 / c
    }'
}

# ---- collision --------------------------------------------------------------
# Two characters overlap when their drawn columns do.  These are the cells the
# renderer will actually paint, so "fits" means "does not overlap anyone else".
_sprite_cells() {   # _sprite_cells CHAR -> "first last" columns
    local name=$1 key w x
    key=${A_VAR[$name]}
    w=$(sprite_width "$key" "$key")
    x=$(awk -v p="${A_POS[$name]}" -v c="$COLS" 'BEGIN{ printf "%d", p * c + 1 }')
    printf '%s %s\n' "$x" $((x + w - 1))
}

_cols_of() {   # _cols_of POS WIDTH -> "first last"
    awk -v p="$1" -v w="$2" -v c="$COLS" 'BEGIN{
        x0 = int(p * c + 1); printf "%d %d\n", x0, x0 + w - 1 }'
}

_rects_overlap() {   # _rects_overlap a0 a1 b0 b1
    local a0=$1 a1=$2 b0=$3 b1=$4
    (( a0 <= b1 && b0 <= a1 ))
}

# Does a character of width WIDTH_at POS fit without touching anyone else and
# without running off the screen?
_fits_at() {   # _fits_at SKIP_NAME POS WIDTH
    local skip=$1 pos=$2 w=$3 name x0 x1 o0 o1
    read -r x0 x1 <<< "$(_cols_of "$pos" "$w")"
    (( x0 >= 1 && x1 <= COLS - 1 )) || return 1
    for name in "${!A_VAR[@]}"; do
        [[ $name == "$skip" ]] && continue
        [[ ${A_ALPHA[$name]:-0} == 0 ]] && continue
        read -r o0 o1 <<< "$(_sprite_cells "$name")"
        _rects_overlap "$x0" "$x1" "$o0" "$o1" && return 1
    done
    return 0
}

# ---- packing ---------------------------------------------------------------
# Positions are literal, so laying characters out means solving "where do these
# W1..Wn widths go" -- with art this wide the slots do not always fit.  Pack
# left to right and report where each one ends up; when they cannot all fit,
# they will overlap, and that is the scene's problem rather than something to
# silently paper over.
ddlc_pack() {   # ddlc_pack W1 W2 ... -> "x1 x2 ..." (fractions, left edges)
    local -a want=("$@") pos=() c=$COLS gap=2 total=0 i n=${#want[@]}
    for i in "${want[@]}"; do total=$((total + i)); done
    total=$((total + gap * (n - 1)))
    local spare=$(( (c - 1) - total ))
    (( spare < 0 )) && spare=0
    local cur=$(( spare / 2 ))
    for ((i = 0; i < n; i++)); do
        pos+=("$(awk -v x="$cur" -v c="$c" 'BEGIN{ printf "%.6f", x / c }')")
        cur=$(( cur + want[i] + gap ))
    done
    printf '%s\n' "${pos[*]}"
}

# ---- where does a character stop when she slides in? ------------------------
# Nearest spot to POS (packed against the side she came from) that shows her
# whole body and overlaps nobody.  Steps in single cells so a tight screen
# still finds the tightest gap that works.
_settle_pos() {   # _settle_pos CHAR POS FROM_SIDE WIDTH -> fraction
    local skip=$1 pos=$2 side=$3 w=$4 c=$COLS
    local dir=-1 guard=0 x p
    # scan outward from POS, starting towards the side she came from, so she
    # stops as close to that edge as she can rather than drifting to the middle
    local start_off=0 max=$c
    if [[ $side == left ]]; then dir=-1; else dir=1; fi
    for (( i = 0; i <= max; i++ )); do
        for d in "$dir" "$(( -dir ))"; do
            p=$(awk -v p="$pos" -v i="$i" -v d="$d" -v c="$c" 'BEGIN{ printf "%.6f", p + d * i / c }')
            if _fits_at "$skip" "$p" "$w"; then printf '%s\n' "$p"; return 0; fi
        done
    done
    # Nothing fits -- the screen is genuinely too full for her.  Overlapping a
    # little beats overlapping a lot, so take the spot that covers the least of
    # whoever is already there, packed against the edge she came from.
    local best=$pos bestcost=999999 cost
    for (( i = 0; i <= max; i++ )); do
        p=$(awk -v p="$pos" -v i="$i" -v d="$dir" -v c="$c" 'BEGIN{ printf "%.6f", p + d * i / c }')
        read -r x0 x1 <<< "$(_cols_of "$p" "$w")"
        cost=0
        for name in "${!A_VAR[@]}"; do
            [[ $name == "$skip" ]] && continue
            [[ ${A_ALPHA[$name]:-0} == 0 ]] && continue
            read -r o0 o1 <<< "$_sprite_cells_cached"
        done
        cost=$(awk -v p="$p" -v w="$w" -v c="$c" 'BEGIN{ printf "%d", (p < 0.001 || p + w / c > 1) ? 1 : 0 }')
        (( cost < bestcost )) && { bestcost=$cost; best=$p; }
    done
    printf '%s\n' "$best"
}

# enter: slide in from an edge to a spot that fits, remembering where she
# stopped.  `intrude` is enter-then-exit, and `stopintrude` is the exit half on
# its own, which is what a scene needs when the character stays for dialogue.
v_enter() {
    local name=${1:-} side=${2:-left} pos w settle
    [[ -n $name ]] || die "enter wants a character"
    ddlc_resolve_sprite "$name" || die "no such sprite: $name"
    if on_screen "$name"; then
        die "enter: '$name' is already on screen (use move, or leave first)"
    fi
    snapshot
    A_VAR[$name]=$REPLY
    pos=${POS_HINT:-$(awk -v c="$COLS" 'BEGIN{printf "%.4f", 0.5}')}
    w=$(sprite_width "$REPLY" "$REPLY")
    # she starts off screen; where she stops depends on who is already there
    A_POS[$name]=$(_edge_pos "$side" "$name")
    A_ALPHA[$name]=1; A_SCALE[$name]=1
    S_ALPHA[$name]=1; S_SCALE[$name]=1
    S_POS[$name]=${A_POS[$name]}
    settle=$(_settle_pos "$name" "$pos" "$side" "$w")
    T_POS[$name]=$settle
    T_ALPHA[$name]=1; T_SCALE[$name]=1
    ENTER_SIDE[$name]=$side
    ENTER_POS[$name]=$settle
    tween "$MOVE_MS"
}

# exit: slide out to an edge.  Defaults to the side she entered from, so a
# character leaves the way she came unless the scene says otherwise.
v_exit() {
    local name=${1:-} side=${2:-}
    on_screen "$name" || return 0
    [[ -n $side ]] || side=${ENTER_SIDE[$name]:-right}
    snapshot
    T_POS[$name]=$(_edge_pos "$side" "$name")
    T_ALPHA[$name]=${A_ALPHA[$name]}
    T_SCALE[$name]=${A_SCALE[$name]}
    tween "$MOVE_MS"
    unset 'A_VAR[$name]' 'A_POS[$name]' 'A_ALPHA[$name]' 'A_SCALE[$name]' \
          'ENTER_SIDE[$name]' 'ENTER_POS[$name]'
}

# intrude: in, a beat, straight back out.  She appears at the nearest spot to
# the request that her whole body fits in, and leaves the way she came.
v_intrude() {
    local name=${1:-} side=${2:-left}
    [[ -n $name ]] || die "intrude wants a character"
    local hint=${POS_HINT:-}
    if [[ -z $hint ]]; then
        if [[ $side == left ]]; then hint=0.0; else hint=1.0; fi
    fi
    POS_HINT=$hint v_enter "$name" "$side"
    sleep "${INTRUDE_HOLD:-0.45}"
    v_exit "$name" "$side"
}

# stopintrude: she is on screen from an earlier `enter` and now leaves.  Use
# this instead of `intrude` when she has dialogue while she is there.
v_stopintrude() {
    local name=${1:-} side=${2:-}
    v_exit "$name" "$side"
}

v_say() {
    local rest=$*
    local who=${rest%%:*} text=${rest#*:}
    text=${text# }
    printf '%s' "$ESC[0m"
    draw_dialogue "$who" "$text"
}

v_text() { draw_dialogue "" "$*"; }

v_pause() {
    local ms=${1:-400}
    sleep "$(awk -v m="$ms" 'BEGIN{printf "%.3f", m / 1000}')"
}

# a character's art can be drawn at the wrong size relative to the others; this
# sets her base scale for the rest of the scene (does not affect anyone else)
v_scale() {
    local name=${1:-} sc=${2:-1}
    [[ -n $name ]] || die "scale wants a character"
    if [[ $sc == *% ]]; then sc=$(awk -v n="${sc%\%}" 'BEGIN{printf "%.4f", n / 100}'); fi
    ddlc_resolve_sprite "$name" || die "no such sprite: $name"
    # keyed by the sprite path too, so `scale sayori/3a 60%` and a bare
    # `scale sayori 60%` behave the same for the art they name
    BASE_SCALE[$name]=$sc
    BASE_SCALE[$(ddlc_character_of "$REPLY")]=$sc
    BASE_SCALE[$REPLY]=$sc
}

v_clear() { clear_cast; BG=""; printf '%s[H%s[2J' "$ESC" "$ESC"; }
v_allhide() { clear_cast; }

# ---- dialogue box ----------------------------------------------------------
# One line, on the bottom row: "<name>: <text>", truncated to the terminal.
# The state is redrawn underneath so the box sits over the scene; a real
# dialogue system (wrapping, typewriter, choices) comes later.
draw_dialogue() {
    local who=$1 text=$2 line n
    if [[ -n $who ]]; then line="$who: $text"; else line="$text"; fi
    # The dialogue goes on the last row, and the last row's final cell is left
    # alone: writing it leaves the cursor "pending" and the next cursor move
    # wraps and scrolls the whole screen.  So the text is trimmed to COLS-2
    # cells and the padding stops two cells short of the edge.
    # Trim to COLS-4 *cells* (a braille glyph is 3 bytes but one column), in
    # plain bash: the .ans widths are per-byte UTF-8 and awk's substr counts
    # bytes, which is how a long line ended up wider than the terminal.
    local out="" cells=0 ch
    while IFS= read -r -n1 ch; do
        [[ -z $ch ]] && continue
        if (( cells >= COLS - 4 )); then break; fi
        out+=$ch
        cells=$(( cells + 1 ))
    done < <(printf '%s' "$line")
    line=$out
    printf '%s[%d;1H%s[0m %s' "$ESC" "$ROWS" "$ESC" "$line"
}

# ---- main ------------------------------------------------------------------
_plan=$(mktemp "${TMPDIR:-/tmp}/ddlc-scene.XXXXXX") || die "cannot create a temp file"
cleanup() {
    rm -f "$_plan"
    printf '%s[0m%s[?25h' "$ESC" "$ESC"
    tput cnorm 2>/dev/null || true
    return 0
}
trap cleanup EXIT

if [[ -t 1 ]]; then
    printf '%s[?25l' "$ESC"
    printf '%s[H%s[2J' "$ESC" "$ESC"
fi

# ---- run -------------------------------------------------------------------
ln=0
while IFS= read -r line || [[ -n $line ]]; do
    ln=$((ln + 1))
    line=${line%%#*}
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    [[ -z $line ]] && continue
    if [[ $line == *:* && $line != bg* && $line != cast* ]]; then
        v_say "$line"        # "name: text" shorthand
        continue
    fi
    verb=${line%% *}
    rest=""
    [[ $line == *" "* ]] && rest=${line#* }
    # shellcheck disable=SC2086
    case $verb in
        bg)       v_bg $rest ;;
        cast)     v_cast $rest ;;
        place)    v_place $rest ;;
        move)     v_move $rest ;;
        appear)   v_appear $rest ;;
        leave)    v_leave $rest ;;
        enter)    v_enter $rest ;;
        exit)     v_exit $rest ;;
        intrude)  v_intrude $rest ;;
        stopintrude) v_stopintrude $rest ;;
        say)      v_say "$rest" ;;
        text)     v_text "$rest" ;;
        pause)    v_pause $rest ;;
        clear)    v_clear ;;
        allhide)  v_allhide ;;
        scale)    v_scale $rest ;;
        *)        die "line $ln: don't know '$verb' (try --verbs)" ;;
    esac
done < "$SCENE"

if [[ -t 1 ]]; then sleep 0.3; fi
exit 0
