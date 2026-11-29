#!/usr/bin/env bash
# A self-contained experiment: draw outlined text as pixels in terminal cells.
# This does not alter the game's normal dialogue renderer. ImageMagick is used
# only by this preview; the game itself does not require it.
set -euo pipefail

cols=0
wait_for_key=1
while (($#)); do
    case $1 in
        --cols) cols=${2:?--cols needs a number}; shift 2 ;;
        --no-wait) wait_for_key=0; shift ;;
        -h|--help)
            printf 'Usage: %s [--cols N] [--no-wait]\n' "$0"
            printf 'Preview rasterized, outlined dialogue; requires ImageMagick convert.\n'
            exit 0 ;;
        *) printf 'outline-preview: unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
done
command -v convert >/dev/null 2>&1 || {
    printf 'outline-preview: this experiment needs ImageMagick (convert).\n' >&2; exit 1;
}
[[ $cols =~ ^[0-9]+$ ]] || { printf 'outline-preview: invalid width\n' >&2; exit 2; }
if (( cols == 0 )); then
    cols=$(tput cols 2>/dev/null || printf 80)
    [[ $cols =~ ^[0-9]+$ ]] || cols=80
fi
# Reserve the last column so terminal autowrap never scrolls the screen.
(( cols >= 80 )) || { printf 'outline-preview: use a terminal at least 80 columns wide.\n' >&2; exit 1; }
width=$(( cols - 1 ))
# This is intentionally a real pixel font, not normal text surrounded by a
# rectangle: the stroke is drawn around the glyph before rasterization. Two
# image pixels become one terminal cell using the upper-half-block character.
# The fixed example is split across lines to remain readable on an 80-column tty.
cleanup() { printf '\033[0m\033[?25h'; }
trap cleanup EXIT
if [[ -t 1 ]]; then printf '\033[?25l\033[H\033[2J'; fi

LC_ALL=C convert -size "${width}x44" xc:black \
    -fill '#ffffff' -stroke none -draw 'rectangle 0,0 49,11' \
    -fill '#ffb6d7' -draw "rectangle 0,12 $((width - 1)),43" \
    -font DejaVu-Sans-Bold -pointsize 10 -stroke '#834075' -strokewidth 1 \
    -fill '#ffffff' -annotate +2+10 'Monika' \
    -stroke none -annotate +2+10 'Monika' \
    -stroke '#000000' -strokewidth 1 -fill '#ffffff' \
    -annotate +2+22 'Welcome to' \
    -annotate +2+32 'the club!' \
    -annotate +2+42 'Tea time!' \
    -stroke none -annotate +2+22 'Welcome to' \
    -annotate +2+32 'the club!' \
    -annotate +2+42 'Tea time!' \
    -depth 8 txt:- |
LC_ALL=C awk -v width="$width" '
function hexval(c) { return index("0123456789ABCDEF", toupper(c)) - 1 }
function rgb(h,    r,g,b) {
    r=hexval(substr(h,1,1))*16+hexval(substr(h,2,1))
    g=hexval(substr(h,3,1))*16+hexval(substr(h,4,1))
    b=hexval(substr(h,5,1))*16+hexval(substr(h,6,1))
    return r ";" g ";" b
}
/^#/ { next }
{
    split($1, a, /[:,]/); x=a[1]+0; y=a[2]+0
    h=$3; sub(/^#/, "", h); color=rgb(substr(h,1,6))
    if (y % 2 == 0) { top[x]=color; next }
    if (x == 0) printf "\033[%d;1H", int(y/2)+1
    printf "\033[38;2;%sm\033[48;2;%sm▀", top[x], color
    if (x == width-1) printf "\033[0m"
}
END { printf "\033[0m" }
'
# Put instructions after the preview rather than overwriting a pixel row.
printf '\033[23;1H\033[0m%s' 'Outlined-text experiment (press any key to leave)'
if (( wait_for_key )) && [[ -t 1 ]] && { true > /dev/tty; } 2>/dev/null; then
    IFS= read -r -s -n1 _ < /dev/tty || true
fi
printf '\033[0m\n'
