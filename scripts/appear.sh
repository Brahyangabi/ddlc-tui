#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# appear.sh -- DDLC-style "character appears" animation for a truecolor .ans
#
# In DDLC a doli fades into her spot and sits a touch bigger while she has the
# floor.  A terminal cell has a single foreground and a single background
# colour, so a sprite cannot be alpha-blended against the pixels behind it the
# way a png is.  These sprites are drawn as solid braille cells, though, so the
# fade can still be real: every cell colour is scaled by the frame's alpha,
# which is what fading the art out to black would do on a per-pixel basis.
# The "slightly bigger" part is a nearest-neighbour resample anchored at her
# feet, so she grows in place instead of sliding or losing her shoes.
#
# Usage:
#   scripts/appear.sh                          # test sprite, default look
#   scripts/appear.sh -f sprites/yuri/act-1/x.ans --bg bgs/classroom.ans
#   scripts/appear.sh -e 1.12 -n 30 --fps 60   # stronger zoom, smoother
#
# Options:
#   -f, --file PATH      .ans sprite                       (default: test sprite)
#       --bg PATH        .ans background to appear in front of
#       --key HEX        colour treated as transparent, standing in for the alpha
#                        channel of DDLC's pngs.  Default 000000 (the black box
#                        these sprites are drawn on) whenever the sprite is put
#                        over anything; "none" turns keying off entirely.
#       --key-flood      only key the key-coloured region connected to the edge
#                        of the art (default when a background is given: these
#                        sprites have real black pixels inside her hair).
#       --key-all        key every cell of that colour, holes included.
#   -s, --start-scale N  scale on the first frame          (default 0.94)
#   -e, --end-scale N    scale once settled                (default 1.06)
#   -n, --frames N       number of frames                  (default 24)
#       --fps N          frames per second                 (default 30)
#   -g, --gamma N        fade curve; <1 lifts the shadows (default 0.8)
#   -x, --x COL          left column for the sprite        (default: centred)
#   -y, --y ROW          top row for the sprite            (default: bottom)
#       --cols N         act as if the terminal is N wide   (default: query)
#       --rows N         act as if the terminal is N tall   (default: query)
#       --hold SEC       keep the settled frame up          (default: 0.8)
#       --static         draw only the settled frame
#       --no-clear       don't clear the screen first
#   -h, --help
#
# Notes:
#   * truecolor (24-bit) terminal required, and every cell of the art is drawn
#     as a solid glyph + space lookalike, so nothing is quantised: at the last
#     frame the output colours are exactly the colours in the .ans.
#   * awkward sizes are clamped, not crashed: the sprite is centred if it fits
#     and pinned to the top-left if it does not.
#
# Needs: bash 4+, awk, tput (ncurses-bin).  Exit: 0 ok, 1 bad args, 2 not a tty.
# ---------------------------------------------------------------------------
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
root=$(cd -- "$here/.." && pwd)

SPRITE="$root/sprites/natsuki/act-1/Turnedaway3.ans"
BG=""
SCALE0=0.94
SCALE1=1.06
FRAMES=24
FPS=30
GAMMA=0.8
OFFX=0
OFFY=0
COLS=0
ROWS=0
HOLD=0.8
KEY=""
FLOOD=""          # "" = decide from the other options
STATIC=0
CLEAR=1

die() { printf 'appear.sh: %s\n' "$1" >&2; exit "${2:-1}"; }

# the header comment is the manual: it sits between the two ruler lines
help() {
    local line seen=0 skip=1
    while IFS= read -r line; do
        if ((skip)); then skip=0; continue; fi
        if [[ $line == '# ---'* ]]; then
            ((seen++)) && break
            continue
        fi
        printf '%s\n' "${line:2}"
    done < "${BASH_SOURCE[0]}"
}

while (($#)); do
    case $1 in
        -f|--file)        SPRITE=${2?}; shift 2 ;;
        --bg)             BG=${2?}; shift 2 ;;
        --key)            KEY=${2?}; shift 2 ;;
        --key-flood)      FLOOD=1; shift ;;
        --key-all)        FLOOD=0; shift ;;
        -s|--start-scale) SCALE0=${2?}; shift 2 ;;
        -e|--end-scale)   SCALE1=${2?}; shift 2 ;;
        -n|--frames)      FRAMES=${2?}; shift 2 ;;
        --fps)            FPS=${2?}; shift 2 ;;
        -g|--gamma)       GAMMA=${2?}; shift 2 ;;
        -x|--x)           OFFX=${2?}; shift 2 ;;
        -y|--y)           OFFY=${2?}; shift 2 ;;
        --cols)           COLS=${2?}; shift 2 ;;
        --rows)           ROWS=${2?}; shift 2 ;;
        --hold)           HOLD=${2?}; shift 2 ;;
        --static)         STATIC=1; shift ;;
        --no-clear)       CLEAR=0; shift ;;
        -h|--help)        help; exit 0 ;;
        *)                die "unknown option: $1 (try --help)" ;;
    esac
done

[[ -r $SPRITE ]] || die "cannot read sprite: $SPRITE"
[[ -z $BG || -r $BG ]] || die "cannot read background: $BG"
[[ $SCALE0 =~ ^[0-9]*\.?[0-9]+$ && $SCALE1 =~ ^[0-9]*\.?[0-9]+$ ]] ||
    die "--start-scale/--end-scale must be numbers"
[[ $GAMMA =~ ^[0-9]*\.?[0-9]+$ ]] || die "--gamma must be a number"
for v in FRAMES FPS OFFX OFFY COLS ROWS; do
    [[ ${!v} =~ ^[0-9]+$ ]] || die "bad number: ${!v}"
done
((FRAMES > 0)) || die "--frames must be at least 1"
((FPS > 0 && FPS <= 1000)) || die "--fps must be between 1 and 1000"
awk -v a="$SCALE0" -v b="$SCALE1" 'BEGIN{exit !(a > 0 && b >= a)}' ||
    die "need 0 < --start-scale <= --end-scale"

# ---- terminal size ---------------------------------------------------------
if ((COLS == 0)); then
    if [[ -t 1 ]]; then COLS=$(tput cols 2>/dev/null || echo 80)
    else COLS=${COLUMNS:-80}; fi
fi
if ((ROWS == 0)); then
    if [[ -t 1 ]]; then ROWS=$(tput lines 2>/dev/null || echo 24)
    else ROWS=${LINES:-24}; fi
fi

((STATIC)) || [[ -t 1 ]] ||
    die "stdout is not a terminal (use --static to render the settled frame)"

COMMON=(
    -v FRAMES="$FRAMES" -v SCALE0="$SCALE0" -v SCALE1="$SCALE1"
    -v GAMMA="$GAMMA" -v OFFX="$OFFX" -v OFFY="$OFFY"
    -v TCOLS="$COLS" -v TROWS="$ROWS" -v BG="$SPRITE"
)
# ---- transparent key colour -----------------------------------------------
# The sprites are drawn on a black box (that is what makes the fade on black
# look right), but over a background that box must vanish, like the alpha
# channel of DDLC's pngs.  Default to black when there is a background.
if [[ -z $KEY ]]; then
    if [[ -n $BG ]]; then KEY=000000; else KEY=none; fi
fi
# a backdrop box is what a sprite fades into when it has nothing to stand on;
# keying it away is only meaningful when something is underneath
if [[ $KEY == none ]] && ((CLEAR == 0)); then
    KEY=000000
fi
[[ -z $FLOOD ]] && { [[ -n $BG ]] && FLOOD=1 || FLOOD=0; }
if [[ $KEY != none ]]; then
    KEY=${KEY#\#}
    [[ $KEY =~ ^[0-9a-fA-F]{6}$ ]] || die "--key wants RRGGBB or none, got '$KEY'"
    COMMON+=(-v HASKEY=1 -v KEYFLOOD="$FLOOD"
             -v KEYR=$((16#${KEY:0:2}))
             -v KEYG=$((16#${KEY:2:2}))
             -v KEYB=$((16#${KEY:4:2})))
fi

# the background, if any, is the first input file: appear.awk paints it once
FILES=()
if [[ -n $BG ]]; then
    FILES+=("$BG")
    COMMON+=(-v HAS_BG=1)
fi
FILES+=("$SPRITE")
ESC=$'\e'
cleanup() { printf '%s[0m%s[?25h' "$ESC" "$ESC"; tput cnorm 2>/dev/null || true; }
trap cleanup EXIT

# Time in microseconds since the epoch.  EPOCHREALTIME (bash 5) is ~1000x
# cheaper than a `date` fork, which matters because we time one frame at a time.
if [[ -n ${EPOCHREALTIME:-} ]]; then
    now() { NOW=${EPOCHREALTIME/./}; }     # seconds.ffffff -> microseconds
else
    now() { NOW=$(date +%s%6N); }
fi

# Wait until the given microsecond timestamp.  Sleeping and then spinning the
# last couple of milliseconds is the only way to get frames that are both
# accurate and cheap: a bare `sleep 0.033` overshoots by ~1.3ms and blocks in
# 4ms scheduler ticks, and burning the whole wait would peg a core.
hold_until() {
    local target=$1 left
    while :; do
        now
        left=$((target - NOW))
        ((left <= 0)) && return
        if ((left > 1500)); then sleep 0.001; fi
    done
}

if ((STATIC)); then
    LC_ALL=C awk "${COMMON[@]}" -v FRAME0="$FRAMES" -v FRAME_LAST="$FRAMES" \
        -v STATIC=1 -v PAINT_STAGE=1 -v INTERVAL=0 \
        -f "$here/lib/appear.awk" "${FILES[@]}"
    exit 0
fi

# Render and show one frame at a time.  Parsing+rendering a frame is ~12ms, so
# a shell round-trip per frame costs nothing, and it means the terminal never
# has to swallow the whole animation at once.
#
# Frame f is due at t0 + f/fps.  Deadlines come from t0 rather than from the
# previous frame so a slow frame is caught up instead of pushing the rest late.
tput civis 2>/dev/null || printf '%s[?25l' "$ESC"
((CLEAR)) && printf '%s[H%s[2J' "$ESC" "$ESC"

now
t0=$NOW
for ((f = 1; f <= FRAMES; f++)); do
    LC_ALL=C awk "${COMMON[@]}" -v FRAME0="$f" -v FRAME_LAST="$f" \
        -v PAINT_STAGE="$((f == 1))" -v STATIC=1 -v INTERVAL=0 \
        -f "$here/lib/appear.awk" "${FILES[@]}"
    ((f < FRAMES)) && hold_until $(( t0 + (f * 1000000 + FPS / 2) / FPS ))
done

[[ $HOLD != 0 ]] && sleep "$HOLD"
exit 0
