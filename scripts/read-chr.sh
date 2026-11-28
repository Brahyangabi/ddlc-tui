#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# read-chr.sh -- read a .chr file the way the game's own screen would.
#
# The .chr files are not text files with a different extension: each is whatever
# the character left behind.
#
#   sayori.chr   Ogg Vorbis   a voice recording
#   natsuki.chr  JPEG         a picture
#   monika.chr   PNG          a picture
#   yuri.chr     base64       a long note, encoded
#
# `read-chr.sh FILE` works out which, and shows text in the dialogue box, prints
# what an image or a recording is, and decodes the base64 so the note is
# readable.  The note is long, so it pages: space for the next screen, q to
# leave.  Nothing here is specific to one character -- the type is sniffed from
# the bytes, which is what a game that was handed these files would have to do.
#
#   scripts/read-chr.sh filesystem/characters/yuri.chr
#   scripts/read-chr.sh "$(scripts/lib/... )"   # path from the working copy
# ---------------------------------------------------------------------------
set -uo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DDLC_ROOT=${DDLC_ROOT:-$(cd -- "$here/.." && pwd)}
export DDLC_ROOT

ESC=$'\\e'
die() { printf 'read-chr.sh: %s\n' "$1" >&2; exit "${2:-1}"; }

FILE=""
COLS=0
ROWS=0
while (($#)); do
    case $1 in
        --cols) COLS=$2; shift 2 ;;
        --rows) ROWS=$2; shift 2 ;;
        -h|--help) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option: $1" ;;
        *) FILE=$1; shift ;;
    esac
done
[[ -n $FILE ]] || die "give me a .chr file"
[[ -r $FILE ]] || die "cannot read: $FILE"

(( COLS )) || COLS=$(tput cols 2>/dev/null || echo 80)
(( ROWS )) || ROWS=$(tput lines 2>/dev/null || echo 24)

# ---- what is this? ---------------------------------------------------------
# Sniffed from the first bytes.  A game reading a file it did not create has to
# do this; the extension means nothing.
_kind() {
    local f=$1 head
    head=$(head -c 4 -- "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')
    case $head in
        89504e47) printf 'png' ;;
        ffd8ff*)  printf 'jpeg' ;;
        4f676753) printf 'ogg' ;;
        *)        printf 'text' ;;
    esac
}

# A base64 file decodes to something sensible; a text file that only *looks*
# base64 (all word characters) is left alone.  The test is whether the decode
# is UTF-8 and mostly printable.
_is_base64() {
    local f=$1
    LC_ALL=C grep -qE '^[A-Za-z0-9+/=[:space:]]+$' "$f" 2>/dev/null || return 1
    base64 -d -- "$f" 2>/dev/null | python3 -c '
import sys
d = sys.stdin.buffer.read()
if len(d) < 64: sys.exit(1)
try: t = d.decode("utf-8")
except Exception: sys.exit(1)
if sum(c.isprintable() or c in "\r\n\t" for c in t) / len(t) < 0.97: sys.exit(1)
' 2>/dev/null
}

_name() { local b; b=$(basename -- "$1" .chr); printf '%s' "$b"; }

# ---- the box ---------------------------------------------------------------
# Same geometry as the scene's dialogue box: 10 cells of margin, two rules,
# and text that wraps at the same width, so a note read here looks like a note
# read there.
_draw_box() {
    local lines_shown=$1 plate=$2
    local margin=10 body_l=11 body_r=$(( COLS - 10 ))
    local box_l=$(( body_l - 1 )) box_r=$(( body_r + 1 ))
    local box_w=$(( box_r - box_l + 1 )) body_w=$(( body_r - body_l + 1 ))
    local body_h=8
    local box_t=$(( ROWS - 1 - body_h - 1 ))
    (( box_t < 4 )) && box_t=4
    local box_b=$(( box_t + body_h + 1 ))
    local out="" row i line
    out+="${ESC}[0m${ESC}[H${ESC}[2J"
    if [[ -n $plate ]]; then
        out+="${ESC}[$(( box_t - 2 ));${box_l}H${ESC}[48;2;0;0;0m${ESC}[38;2;245;245;245m"
        out+="+$(printf '%*s' $(( ${#plate} + 2 )) '' | tr ' ' '-')+"
        out+="${ESC}[$(( box_t - 1 ));${box_l}H${ESC}[48;2;0;0;0m${ESC}[38;2;245;245;245m"
        out+="| $plate |"
    fi
    for (( row = box_t; row <= box_b; row++ )); do
        out+="${ESC}[${row};${box_l}H${ESC}[48;2;0;0;0m${ESC}[38;2;255;106;193m"
        if (( row == box_t || row == box_b )); then
            out+="+$(printf '%*s' $(( box_w - 2 )) '' | tr ' ' '-')+"
        else
            i=$(( row - box_t ))
            if (( i == 1 )); then
                out+="|$(printf '%*s' "$body_w" '')|"
            elif (( i - 1 <= ${#PAGE[@]} )); then
                line=${PAGE[$(( i - 2 ))]}
                out+="|  ${ESC}[38;2;245;245;245m$line${ESC}[38;2;255;106;193m"
                out+="$(printf '%*s' $(( body_w - ${#line} - 2 )) '')|"
            else
                out+="|$(printf '%*s' "$body_w" '')|"
            fi
        fi
    done
    out+="${ESC}[0m"
    printf '%s' "$out"
}

# wrap into PAGE, using the box width; blank lines between paragraphs are kept,
# because the note is written in them
_wrap() {
    local wrapw=$(( COLS - 24 )) text=$1
    (( wrapw < 20 )) && wrapw=20
    PAGE=()
    local -a para=()
    local word cur=""
    while IFS= read -r raw; do
        if [[ -z ${raw//[[:space:]]/} ]]; then
            [[ -n $cur ]] && { para+=("$cur"); cur=""; }
            para+=("")
            continue
        fi
        for word in $raw; do
            if [[ -z $cur ]]; then cur=$word
            elif (( ${#cur} + 1 + ${#word} <= wrapw )); then cur+=" $word"
            else para+=("$cur"); cur=$word
            fi
        done
        [[ -n $cur ]] && { para+=("$cur"); cur=""; }
    done <<< "$text"
    PAGE=("${para[@]}")
}

_pager() {
    local plate=$1 total per page=0 i=0
    per=7          # text rows in the box
    total=${#PAGE[@]}
    (( total )) || { _draw_box 0 "$plate"; return 0; }
    local -a all=("${PAGE[@]}")
    while (( i < total )); do
        PAGE=("${all[@]:i:per}")
        _draw_box "$per" "$plate"
        printf '%s[?25l' "$ESC"
        local k
        # Never read the caller's stdin: when this is called from a scene, stdin
        # is the scene file, and a pager that eats a byte of it truncates the
        # script at the next line.  /dev/tty or nothing.
        if { true >/dev/tty; } 2>/dev/null; then
            IFS= read -r -s -n1 k < /dev/tty || break
        else
            break          # no terminal to page on: one screen, then out
        fi
        case $k in q|Q) break ;; esac
        i=$(( i + per ))
    done
    printf '%s[?25h' "$ESC"
}

# ---- show it ---------------------------------------------------------------
kind=$(_kind "$FILE")
name=$(_name "$FILE")
plate=$(printf '%s' "$name" | sed 's/^./\U&/')

case $kind in
    png|jpeg)
        # An image cannot be a terminal pane; say what it is, and where the
        # picture really lives so it can be opened.
        _wrap "$plate's $kind is still here. It is a picture, $(stat -c%s "$FILE" 2>/dev/null || echo '?') bytes of it, and it opens with any image viewer.

The file itself is $FILE."

        _pager "$plate"
        ;;
    ogg)
        # A recording: play it if there is anything to play it with, and say so
        # if there is not.  Same rule as music -- sound is optional, never fatal.
        message="$plate left a recording. It plays if mpv is here:

  mpv $FILE"
        if command -v mpv >/dev/null 2>&1; then
            _wrap "$message"
            _pager "$plate"
            mpv --no-video --really-quiet -- "$FILE" 2>/dev/null &
        else
            _wrap "$(printf '%s\n\n(No mpv on this machine, so it is silent.)' "$message")"
            _pager "$plate"
        fi
        ;;
    text)
        if _is_base64 "$FILE"; then
            _wrap "$(base64 -d -- "$FILE" 2>/dev/null | tr -d '\r')"
        else
            _wrap "$(tr -d '\r' < "$FILE")"
        fi
        _pager "$plate"
        ;;
esac
