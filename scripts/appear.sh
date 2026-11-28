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
#   scripts/appear.sh                          # natsuki, default look
#   scripts/appear.sh sayori                   # by name
#   scripts/appear.sh sayori --scale 60%       # ...at natsuki's size
#   scripts/appear.sh natsuki --bg bgs/clubroom.ans
#   scripts/appear.sh -e 1 -n 5 --fps 60       # the default look
#   scripts/appear.sh --duration 0.25 -n 15    # 15 frames in a quarter second
#
# Options:
#   -f, --file PATH      .ans sprite, or a sprite *name*: "sayori", "natsuki",
#                        "sayori/3a" ... resolved under sprites/ (a bare word
#                        on the command line works too: `appear.sh sayori`)
#                        (default: natsuki/Turnedaway3)
#       --list           list the sprites that -f can name by short name
#       --bg PATH        .ans background to appear in front of
#       --key HEX        colour treated as transparent, standing in for the alpha
#                        channel of DDLC's pngs.  Default 000000 (the black box
#                        these sprites are drawn on) whenever the sprite is put
#                        over anything; "none" turns keying off entirely.
#       --key-flood      only key the key-coloured region connected to the edge
#                        of the art (default when a background is given: these
#                        sprites have real black pixels inside her hair).
#       --key-all        key every cell of that colour, holes included.
#       --scale N        draw the sprite at N times its natural size, as a
#                        number or a percentage (0.6 == 60%).  This is the
#                        sprite's *size*, as distinct from -s/-e which are the
#                        little pop-in zoom on top of it.
#   -s, --start-scale N  scale on the first frame          (default 0.94)
#   -e, --end-scale N    scale once settled                (default 1.06)
#
# The default is `-e 1 -n 5 --fps 60`: five frames, no extra zoom on top of the
# base size, a third of a second in all.  Long enough to read as a fade and a
# settle, short enough that a scene does not wait on it.
#   -n, --frames N       number of frames                  (default 5)
#       --fps N          frames per second                 (default 60)
#       --speed N        playback multiplier: 2 is twice as fast, 0.5 half
#                        (default 1)
#       --duration SEC   make the whole appear take SEC seconds, whatever
#                        --frames and --fps say; overrides --speed
#   -g, --gamma N        fade curve; <1 lifts the shadows (default 0.8)
#   -x, --x COL          left column for the sprite        (default: centred)
#   -y, --y ROW          top row for the sprite            (default: bottom)
#       --cols N         act as if the terminal is N wide   (default: query)
#       --rows N         act as if the terminal is N tall   (default: query)
#       --hold SEC       keep the settled frame up after the animation
#                        (default 0.4, and 0 exits as soon as it settles: in
#                        game the frame stays put by itself)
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

SPRITE="$root/sprites/natsuki/Turnedaway3.ans"
BG=""
SCALE0=0.94
SCALE1=1.06
FRAMES=5
FPS=60
GAMMA=0.8
OFFX=0
OFFY=0
COLS=0
ROWS=0
HOLD=0.4
SPEED=1
DURATION=""
BASE=1
KEY=""
FLOOD=""          # "" = decide from the other options
BARE=""           # a bare word on the command line: a sprite name
LIST=""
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
        --scale)          BASE=${2?}; shift 2 ;;
        --list)           LIST=1; shift ;;
        -s|--start-scale) SCALE0=${2?}; shift 2 ;;
        -e|--end-scale)   SCALE1=${2?}; shift 2 ;;
        -n|--frames)      FRAMES=${2?}; shift 2 ;;
        --fps)            FPS=${2?}; shift 2 ;;
        --speed)          SPEED=${2?}; shift 2 ;;
        --duration)       DURATION=${2?}; shift 2 ;;
        -g|--gamma)       GAMMA=${2?}; shift 2 ;;
        -x|--x)           OFFX=${2?}; shift 2 ;;
        -y|--y)           OFFY=${2?}; shift 2 ;;
        --cols)           COLS=${2?}; shift 2 ;;
        --rows)           ROWS=${2?}; shift 2 ;;
        --hold)           HOLD=${2?}; shift 2 ;;
        --static)         STATIC=1; shift ;;
        --no-clear)       CLEAR=0; shift ;;
        -h|--help)        help; exit 0 ;;
        # a bare word is a sprite name, so `appear.sh sayori` just works
        -*)               die "unknown option: $1 (try --help)" ;;
        *)                [[ -z $BARE ]] && BARE=$1 && shift ||
                              die "more than one sprite given: $BARE and $1" ;;
    esac
done

# ---- sprite names ----------------------------------------------------------
# A sprite can be given as a path or as a name.  Names are resolved under
# sprites/ so the answer to "can I pick a character" is `appear.sh sayori`
# rather than a path with act directories in it.  A name may be a character
# (`sayori`), a file stem (`3a`), or both (`sayori/3a`); when a character has
# several sprites and one is wanted, the choice is unambiguous or it is refused
# with the list of what it could have meant.
resolve_sprite() {
    local want=$1 hit=() p
    [[ -r $want ]] && { printf '%s\n' "$want"; return 0; }
    want=${want%.ans}
    while IFS= read -r -d '' p; do
        p=${p#"$root/sprites/"}
        [[ $p == *.ans ]] || continue
        p=${p%.ans}
        # "character/stem" as written, else a character dir, else a bare stem
        if [[ $p == "$want" || $p == "$want"/* || ${p##*/} == "$want" ]]; then
            hit+=("$p")
        fi
    done < <(find "$root/sprites" -name '*.ans' -print0 2>/dev/null | sort -z)
    case ${#hit[@]} in
        0) return 1 ;;
        1) printf '%s\n' "$root/sprites/${hit[0]}.ans" ;;
        *) printf 'appear.sh: "%s" is ambiguous, it could be:\n' "$want" >&2
           printf '  %s\n' "${hit[@]}" >&2
           printf 'try --list\n' >&2
           return 2 ;;
    esac
}

if [[ -n ${LIST:-} ]]; then
    while IFS= read -r -d '' p; do
        p=${p#"$root/sprites/"}
        printf '%s\n' "${p%.ans}"
    done < <(find "$root/sprites" -name '*.ans' -print0 2>/dev/null | sort -z)
    exit 0
fi

[[ -z ${BARE:-} ]] || SPRITE=$BARE
resolved=$(resolve_sprite "$SPRITE") || {
    rc=$?
    ((rc == 2)) && exit 1
    die "no such sprite: $SPRITE (try --list)"
}
SPRITE=$resolved
[[ -r $SPRITE ]] || die "cannot read sprite: $SPRITE"
[[ -z $BG || -r $BG ]] || die "cannot read background: $BG"
# --scale takes 0.6 or 60%; both mean the same thing
if [[ $BASE == *% ]]; then
    BASE=${BASE%\%}
    awk -v b="$BASE" 'BEGIN{exit !(b ~ /^[0-9]*\.?[0-9]+$/ && b > 0)}' ||
        die "--scale wants a positive number or percentage, got '${BASE}%'"
    BASE=$(awk -v b="$BASE" 'BEGIN{printf "%.6f", b / 100}')
fi
[[ $BASE =~ ^[0-9]*\.?[0-9]+$ ]] || die "--scale must be a number"
awk -v b="$BASE" 'BEGIN{exit !(b > 0)}' || die "--scale must be greater than 0"
# the pop-in zoom rides on top of the base size
SCALE0=$(awk -v b="$BASE" -v s="$SCALE0" 'BEGIN{printf "%.6f", b * s}')
SCALE1=$(awk -v b="$BASE" -v s="$SCALE1" 'BEGIN{printf "%.6f", b * s}')

[[ $SCALE0 =~ ^[0-9]*\.?[0-9]+$ && $SCALE1 =~ ^[0-9]*\.?[0-9]+$ ]] ||
    die "--start-scale/--end-scale must be numbers"
[[ $GAMMA =~ ^[0-9]*\.?[0-9]+$ ]] || die "--gamma must be a number"
[[ $SPEED =~ ^[0-9]*\.?[0-9]+$ ]] || die "--speed must be a number"
[[ -z $DURATION || $DURATION =~ ^[0-9]*\.?[0-9]+$ ]] ||
    die "--duration must be a number of seconds"
awk -v s="$SPEED" 'BEGIN{exit !(s > 0)}' || die "--speed must be greater than 0"
awk -v d="${DURATION:-1}" 'BEGIN{exit !(d > 0)}' || die "--duration must be greater than 0"
for v in FRAMES FPS OFFX OFFY COLS ROWS; do
    [[ ${!v} =~ ^[0-9]+$ ]] || die "bad number: ${!v}"
done
((FRAMES > 0)) || die "--frames must be at least 1"
((FPS > 0 && FPS <= 1000)) || die "--fps must be between 1 and 1000"
awk -v a="$SCALE0" -v b="$SCALE1" 'BEGIN{exit !(a > 0 && b >= a)}' ||
    die "need 0 < --start-scale <= --end-scale"

# ---- terminal size ---------------------------------------------------------
# tput is the only thing that asks the tty itself, so it is tried first -- but
# it needs $TERM, and when that is missing or "dumb" it fails.  COLUMNS/LINES
# are the next best answer and only then a guess, because guessing 80x24 on a
# 40x12 terminal means writing past the last row, and a terminal that is asked
# to scroll mid-animation leaves every previous frame smeared above the sprite.
if ((COLS == 0)); then
    COLS=$(tput cols 2>/dev/null || true)
    if ! [[ $COLS =~ ^[0-9]+$ ]] || ((COLS == 0)); then COLS=${COLUMNS:-0}; fi
    if ! [[ $COLS =~ ^[0-9]+$ ]] || ((COLS == 0)); then COLS=80; fi
fi
if ((ROWS == 0)); then
    ROWS=$(tput lines 2>/dev/null || true)
    if ! [[ $ROWS =~ ^[0-9]+$ ]] || ((ROWS == 0)); then ROWS=${LINES:-0}; fi
    if ! [[ $ROWS =~ ^[0-9]+$ ]] || ((ROWS == 0)); then ROWS=24; fi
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
cleanup() { printf '%s[0m%s[?25h' "$ESC" "$ESC"; tput cnorm 2>/dev/null || true; return 0; }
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
    # a still is the settled frame, stage included
    LC_ALL=C awk "${COMMON[@]}" -v FRAME0="$FRAMES" -v FRAME_LAST="$FRAMES" \
        -v STATIC=1 -v PAINT_STAGE=1 -v PAINT_FIRST=1 \
        -f "$here/lib/appear.awk" "${FILES[@]}"
    exit 0
fi

tput civis 2>/dev/null || printf '%s[?25l' "$ESC"
((CLEAR)) && printf '%s[H%s[2J' "$ESC" "$ESC"

# How long the whole thing should take, in microseconds.  --duration wins;
# otherwise frames / (fps * speed).  Either way it is split evenly across the
# frames (with the remainder spread over them so nothing drifts), because a
# multiplier like 1.5 does not divide 1e6 evenly.
TOTAL_US=$(awk -v n="$FRAMES" -v f="$FPS" -v s="$SPEED" -v d="$DURATION" 'BEGIN{
    if (d != "") printf "%d", d * 1000000
    else          printf "%d", n * 1000000 / (f * s) + 0.5
}')
STEP_US=$((TOTAL_US / FRAMES))
STEP_REST=$((TOTAL_US - STEP_US * FRAMES))

MARK=$'\x1e'

# ---- render and play, at the same time -------------------------------------
# Frames used to be rendered to a temp file in full and only then played, so a
# 24-frame render (387ms with the clubroom) was dead time on a black screen
# before anything moved.  Now the renderer streams into a fifo and playback
# starts on frame 1, while frames 2..N are still being computed.
#
# The fifo needs a reader holding it open across the gap between one pacer and
# the next, which is what fd 3 is: a subshell that opens it read-write (so the
# open itself does not block) and then does nothing but sleep.  Without that,
# the write end of ff[1] needs handing over as well, or the fifo sees its last
# writer close and the renderer's next write gets EPIPE.
# Only one process may hold the write end, and it must hold it until the last
# frame is written: as soon as the fifo has no writers the next one to open it
# blocks forever waiting for a reader.
#
# So awk gets the fifo as its stdout directly, and hands the pacer a second copy
# of it (fd 4) which the *shell* then reads.  awk holding fd 4 is what keeps the
# fifo open for the whole render, even while the pacer is between frames.
fifo=$(mktemp -u "${TMPDIR:-/tmp}/ddlc-appear.XXXXXX") || die "cannot create a temp file"
mkfifo "$fifo" || die "cannot create a fifo"
trap 'rm -f "$fifo"; cleanup' EXIT

LC_ALL=C awk "${COMMON[@]}" -v FRAME0=1 -v FRAME_LAST="$FRAMES" \
    -v PAINT_STAGE=1 -v PAINT_FIRST=1 -v STATIC=1 -v SEP=1 \
    -f "$here/lib/appear.awk" "${FILES[@]}" > "$fifo" 4>"$fifo" &
renderer=$!
trap 'kill "${renderer:-}" 2>/dev/null || :; rm -f "$fifo"; cleanup' EXIT
exec 3< "$fifo"          # unblocks once awk has opened its end

# Show one frame per deadline.  A frame is a run of rows ending in a marker
# line; the marker can share its line with the frame's last row.  Frame 1 is the
# background on its own (the stage), so the screen has something on it as soon
# as rendering has started rather than staying black until the first sprite
# frame is ready.
#
# The newline that delimits each row is a *file* artefact, not something to
# write.  It used to be kept and printed, which cost nothing while every row
# opened with a cursor move to column 1 -- but at the bottom-right cell a
# written newline scrolls the screen, and scrolled frames leave the previous
# ones smeared above the sprite (the "Act 2" trail).  Every row carries its own
# absolute cursor move, so nothing is lost by dropping it.  Stripping the \r
# too: the tty turns each \n into CRLF on the way in.
f=0
buf=""
while :; do
    IFS= read -r -u 3 line || break
    if [[ $line == *"$MARK"* ]]; then
        body=${line%%"$MARK"*}
        body=${body%$'\r'}
        [[ -n $body ]] && buf+=$body
        if ((f == 0)); then
            # The first frame is the stage on its own: it is painted the moment
            # the background has finished parsing, while the frames after it are
            # still being rendered.  No sleep: the deadline is "now".
            printf '%s' "$buf"
            buf=""
        else
            now
            if ((f == 1)); then t0=$NOW; fi   # clock starts at the real frame 1
            if ((f > 1)); then
                hold_until $(( t0 + (f - 1) * STEP_US + (f - 1) * STEP_REST / FRAMES ))
            fi
            printf '%s' "$buf"
            buf=""
        fi
        f=$((f + 1))
        # if the renderer is ahead of the clock the read below returns at once;
        # if it is behind, this is where we wait for it
    else
        line=${line%$'\r'}
        buf+=$line
    fi
done
wait "$renderer" 2>/dev/null || true
exec 3<&-

# not `[[ ... ]] && sleep`, which exits 1 under set -e when --hold 0
if [[ $HOLD != 0 ]]; then sleep "$HOLD"; fi
exit 0
