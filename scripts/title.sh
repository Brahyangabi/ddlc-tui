#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# title.sh -- DDLC's title screen: the art, a menu, and New Game.
#
#   ./scripts/title.sh                 # the whole thing
#   ./scripts/title.sh --player Rio    # skip the name prompt, use this name
#   ./scripts/title.sh --no-wait       # do not wait for keys (for captures)
#
# The art fades in, then the menu appears.  Arrow keys move the selection, space
# or enter chooses.  Nothing starts selected, the list does not wrap (down on
# Close stays on Close), and only the selected entry is drawn bright and bold.
#
# This is its own program, not a scene directive.  scene.sh runs a straight line
# of directives; a title screen is a loop around a menu.  Folding a menu mode
# into the scene runner would make both harder to follow, so they share the
# renderer, the fade and the keyboard instead.
# ---------------------------------------------------------------------------
set -uo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DDLC_ROOT=${DDLC_ROOT:-$(cd -- "$here/.." && pwd)}
export DDLC_ROOT
. "$here/lib/sprites.sh"
. "$here/lib/music.sh"
. "$here/lib/filesystem.sh"
. "$here/lib/saves.sh"
. "$here/lib/prompt.sh"
. "$here/lib/settings.sh"

ESC=$'\e'
COLS=0
ROWS=0
WAIT=1
PLAYER=""
while (($#)); do
    case $1 in
        --cols) COLS=${2?}; shift 2 ;;
        --rows) ROWS=${2?}; shift 2 ;;
        --no-wait) WAIT=0; shift ;;
        --player) PLAYER=${2?}; shift 2 ;;
        -h|--help) sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) printf 'title.sh: unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
done

TITLE_ART="$DDLC_ROOT/startscreens/startscreen1.ans"
TEAM_ART="$DDLC_ROOT/startscreens/teamsalvato.ans"
WARNING_ART="$DDLC_ROOT/startscreens/warning.ans"
SCENE_AFTER="$here/scenes/first-scene-act1.txt"
HELP_URL="https://doki-doki-literature.club/README.html"

# ---- terminal size ----------------------------------------------------------
if ((COLS == 0)); then
    COLS=$(tput cols 2>/dev/null || true)
    [[ $COLS =~ ^[0-9]+$ ]] && ((COLS > 0)) || COLS=${COLUMNS:-80}
fi
if ((ROWS == 0)); then
    ROWS=$(tput lines 2>/dev/null || true)
    [[ $ROWS =~ ^[0-9]+$ ]] && ((ROWS > 0)) || ROWS=${LINES:-24}
fi

# ---- how big is the art? ----------------------------------------------------
# The title art was drawn at a size it belongs at (197x55).  It is drawn 1:1:
# scaling it blurs a picture made of half-cells, and letterboxing or stretching
# it looks like a bug.  On a smaller terminal the art is cropped, which is a real
# loss -- so say so and let the player decide, rather than refusing to start or
# quietly mangling their screen.
if [[ ! -r $TITLE_ART ]]; then
    printf 'title.sh: no title art at %s\n' "$TITLE_ART" >&2
    exit 1
fi
read -r _ _ _ _ ART_W ART_H <<< "$(LC_ALL=C awk -f "$here/lib/measure.awk" "$TITLE_ART")"
ART_TOO_SMALL=0
if (( COLS < ART_W || ROWS < ART_H )); then ART_TOO_SMALL=1; fi

# ---- helpers ----------------------------------------------------------------
_blank() { local n=${1:-0} o=""; while ((n-- > 0)); do o+=" "; done; printf '%s' "$o"; }
_cells() {
    local n=0 ch
    while IFS= read -r -n1 ch; do [[ -n $ch ]] && n=$((n + 1)); done < <(printf '%s' "$1")
    printf '%s' "$n"
}
_centre() {   # _centre WIDTH -> the column that centres it
    local w=$1 c=$(( (COLS - w) / 2 + 1 ))
    (( c < 1 )) && c=1
    printf '%s' "$c"
}

# ---- the menu ---------------------------------------------------------------
MENU=(new load settings help close)
menu_label() {
    case $1 in
        new)      printf '%s' "New Game" ;;
        load)     printf '%s' "Load Game" ;;
        settings) printf '%s' "Settings" ;;
        help)     printf '%s' "Help" ;;
        close)    printf '%s' "Close" ;;
    esac
}
# Buttons are big: bold plus a double-width emphasis, which most terminals render
# as a wider/brighter glyph.  An unselected entry is plain and dim.
FONT_ON=$'\e[1m\e[38;2;255;255;255m'    # bold, white
FONT_OFF=$'\e[22m\e[38;2;200;200;210m'  # normal, dim
FONT_ERR=$'\e[22m\e[38;2;220;60;60m'
esc_rev=$'\e[7m'        # reverse video: the typing caret
esc_revoff=$'\e[27m'

SEL=-1                 # nothing selected at first
DRAWN_SEL=-2           # what the menu on screen reflects
HELP_FAILED=0
MENU_TOP=0 MENU_LEFT=0 MENU_STEP=2
# "close to the left border but not left-middle, a little under middle"
menu_layout() {
    MENU_LEFT=4
    # mid-height, then a little below it
    MENU_TOP=$(( ROWS / 2 + ROWS / 10 ))
    local bottom=$(( MENU_TOP + (${#MENU[@]} - 1) * MENU_STEP ))
    (( bottom > ROWS )) && MENU_TOP=$(( ROWS - (${#MENU[@]} - 1) * MENU_STEP ))
    (( MENU_TOP < 1 )) && MENU_TOP=1
}
menu_layout

_paint_menu() {
    local i row label font out="" seg w pad maxw=0
    for i in "${!MENU[@]}"; do
        label=$(menu_label "${MENU[i]}")
        w=$(_cells "$label")
        (( w > maxw )) && maxw=$w
    done
    for i in "${!MENU[@]}"; do
        label=$(menu_label "${MENU[i]}")
        row=$(( MENU_TOP + i * MENU_STEP ))
        if (( i == SEL )); then font=$FONT_ON; else font=$FONT_OFF; fi
        if [[ ${MENU[i]} == help && $HELP_FAILED == 1 ]]; then font=$FONT_ERR; fi
        w=$(_cells "$label")
        pad=$(( maxw - w + 4 ))          # clear the old, longer label
        out+=$'\e'"[${row};${MENU_LEFT}H$font$label$(_blank "$pad")"$'\e'"[0m"
    done
    printf '%s' "$out"
}

# ---- the name prompt --------------------------------------------------------
NAME_VALUE=""
NAME_FOCUS=1      # 1 = typing, 0 = the OK row has focus
NAME_OPEN=0
PROMPT="Please enter your name:"
MAX_NAME=15
NAME_BAD=0        # set when OK was pressed with an unusable name

# 15 characters max, no spaces, no accents or symbols
_valid_name() { [[ $1 =~ ^[A-Za-z0-9_.!?~-]{1,15}$ ]]; }

# _name_geom -> NL NT NW (left, top, width).  Wide enough for the prompt.
_name_geom() {
    NW=$(( $(_cells "$PROMPT") + 6 ))
    (( NW < 34 )) && NW=34
    (( NW > COLS - 2 )) && NW=$(( COLS - 2 ))
    NL=$(( (COLS - NW) / 2 + 1 ))
    (( NL < 1 )) && NL=1
    # five rows: padding, prompt, field, OK, padding
    NT=$(( (ROWS - 5) / 2 + 1 ))
    (( NT < 1 )) && NT=1
}

_paint_name() {
    _name_geom
    local w=$NW left=$NL top=$NT out="" row
    local body=$'\e[48;2;255;182;215m' text=$'\e[38;2;255;255;255m'
    local dim=$'\e[38;2;255;255;255m'
    # Paint all five rows, including the edges, before adding the content.
    for (( row = top; row <= top + 4; row++ )); do
        out+=$'\e'"[${row};${left}H"$body$(_blank "$w")
    done
    out+=$'\e'"[$(( top + 1 ));$(( left + 2 ))H"$body$text"${PROMPT:0:$(( w - 4 ))}"
    out+=$'\e'"[$(( top + 2 ));$(( left + 2 ))H"$body$text"${NAME_VALUE:0:$(( w - 5 ))}"
    if (( NAME_FOCUS )); then out+=$esc_rev" "$esc_revoff; fi
    out+=$'\e'"[$(( top + 3 ));$(( left + 3 ))H"$body
    if (( NAME_FOCUS )); then
        out+=$dim"  OK"
    else
        out+=$text$'\e[1m'" > OK"$'\e[22m'
    fi
    printf '%s' "$out"$'\e[0m'
}

# ---- painting the stage -----------------------------------------------------
# The art is a background layer, so it goes through render.awk like any other.
# render.awk writes one row per line for backgrounds, which is what a title
# screen wants: the cursor ends up below the art, and the menu is drawn over it
# with absolute cursor moves afterwards.
_paint_art() {   # _paint_art [ALPHA] [FILE]
    local plan a=${1:-1} art=${2:-$TITLE_ART}
    plan=$(mktemp "${TMPDIR:-/tmp}/ddlc-title.XXXXXX") || return 1
    # A background layer, but drawn as a full-screen sprite: the sprite path
    # takes an alpha, which is what fades it in.  Position 1,1 and scale 1 at the
    # art's own size covers the screen exactly.
    printf 'sp 1 title 1 1 1 %s\n' "$a" > "$plan"
    LC_ALL=C awk -v PLAN="$plan" -v TCOLS="$COLS" -v TROWS="$ROWS" \
        -v HASKEY=0 -v KEYFLOOD=0 -f "$here/lib/render.awk" "$plan" "$art" |
        tr -d '\n'
    rm -f "$plan"
}

_paint_all() {
    printf '%s[H' "$ESC"
    _paint_art
    _paint_menu
    (( NAME_OPEN )) && _paint_name
    return 0
}

# ---- keyboard ---------------------------------------------------------------
# Reads /dev/tty, not stdin: a menu that read stdin would consume a piped scene.
# Keys come back one byte at a time; an arrow is ESC [ A (up) / ESC [ B (down).
_tty_raw() {
    [[ -r /dev/tty ]] || return 1
    STTY_SAVED=$(stty -g < /dev/tty 2>/dev/null) || { STTY_SAVED=""; return 1; }
    stty -echo -icanon min 1 time 0 < /dev/tty 2>/dev/null || { _tty_restore; return 1; }
    return 0
}
_tty_restore() {
    [[ -n ${STTY_SAVED:-} ]] || return 0
    stty "$STTY_SAVED" < /dev/tty 2>/dev/null || true
    STTY_SAVED=""
    return 0
}
STTY_SAVED=""
cleanup() {
    music_quit
    _tty_restore
    printf '%s[0m%s[?25h' "$ESC" "$ESC"
    printf '%s[H%s[2J' "$ESC" "$ESC"
    return 0
}

# _key -> REPLY is one of: up down enter space char:<c> other quit
_key() {
    local k k2 k3
    REPLY=other
    IFS= read -r -s -n1 k < /dev/tty || { REPLY=quit; return 1; }
    # `read -n1` returns EMPTY for Enter -- the newline is the terminator.  This
    # is the bug that made Enter close the game.
    case $k in
        '') REPLY=enter; return 0 ;;
        ' ') REPLY=space; return 0 ;;
        q|Q) REPLY=quit; return 0 ;;
        $'\e')
            # an escape on its own is just escape; with [ and a letter it is an
            # arrow
            # NB: never read inside `if ! cmd` -- $? is then the negated status
            if read -r -s -n1 -t 0.05 k2 < /dev/tty; then :; else REPLY=quit; return 0; fi
            # ESC [ B and ESC O B are both "down": application cursor keys mode
            # is a terminal setting, not a bug in the player's keyboard.
            case $k2 in
                '['|O)
                    if read -r -s -n1 -t 0.05 k3 < /dev/tty; then :; else REPLY=other; return 0; fi
                    case $k3 in
                        A) REPLY=up ;; B) REPLY=down ;; C) REPLY=right ;; D) REPLY=left ;;
                        *) REPLY=other ;;
                    esac
                    ;;
                *) REPLY=quit ;;
            esac
            return 0 ;;
        $'\n'|$'\r') REPLY=enter; return 0 ;;
        *) REPLY="char:$k"; return 0 ;;
    esac
}

# ---- actions ----------------------------------------------------------------
open_help() {
    if command -v xdg-open >/dev/null 2>&1 && xdg-open "$HELP_URL" >/dev/null 2>&1; then return 0; fi
    if command -v open >/dev/null 2>&1 && open "$HELP_URL" >/dev/null 2>&1; then return 0; fi
    if command -v sensible-browser >/dev/null 2>&1 && sensible-browser "$HELP_URL" >/dev/null 2>&1; then return 0; fi
    if command -v x-www-browser >/dev/null 2>&1 && x-www-browser "$HELP_URL" >/dev/null 2>&1; then return 0; fi
    return 1
}

# the name prompt is modal: it owns the keyboard until it closes
# Start the game at a scene, from a line.  One place, so New Game and Load Game
# cannot drift apart in what they hand the runner.
_start_game() {   # _start_game SCENE [FROM_LINE] [SAVE_SLOT]
    local scene=$1 from=${2:-0} slot=${3:-}
    music_fade "$MUSIC_FADE"
    _music_send '{"command":["stop"]}'
    MUSIC_NOW=""
    music_sfx_finish
    cleanup
    trap - EXIT
    set -- --player "$PLAYER" --cols "$COLS" --rows "$ROWS"
    (( from > 0 )) && set -- "$@" --from-line "$from"
    [[ -n $slot ]] && set -- "$@" --save-slot "$slot"
    exec "$here/scene.sh" "$@" "$scene"
}

run_name_prompt() {
    NAME_VALUE=${PLAYER:-}
    NAME_FOCUS=1
    NAME_OPEN=1
    NAME_BAD=0
    _paint_all
    local ch
    while :; do
        _key
        case $REPLY in
            quit) return 1 ;;
            up)
                (( NAME_FOCUS == 0 )) && music_sfx select1
                NAME_FOCUS=1; NAME_BAD=0 ;;
            down)
                (( NAME_FOCUS == 1 )) && music_sfx select1
                NAME_FOCUS=0; NAME_BAD=0 ;;
            space|enter)
                # space is not a name character, so in the field it means
                # "confirm what I typed"; Enter does the same, and on the OK row
                # either one commits
                if _valid_name "$NAME_VALUE"; then
                    music_sfx select2
                    PLAYER=$NAME_VALUE
                    NAME_OPEN=0
                    return 0
                fi
                # nothing usable typed: stay put and say nothing, the field is
                # already the obvious place to look
                ;;
            char:*)
                (( NAME_FOCUS )) || continue
                ch=${REPLY#char:}
                if [[ $ch == $'\x7f' || $ch == $'\b' ]]; then
                    (( ${#NAME_VALUE} > 0 )) && NAME_VALUE=${NAME_VALUE%?}
                elif (( $(_cells "$NAME_VALUE") < MAX_NAME )) && [[ $ch =~ ^[A-Za-z0-9_.!?~-]$ ]]; then
                    NAME_VALUE+=$ch
                fi
                ;;
            *) : ;;
        esac
        (( NAME_OPEN )) && _paint_name
    done
}

# _confirm_small -- say what is about to be lost and ask.  Runs before the screen
# is taken over, so the question is on the normal screen and survives Ctrl-C
# without leaving the terminal in raw mode.
_confirm_small() {
    printf '\n'
    printf '  This terminal is %dx%d cells.\n' "$COLS" "$ROWS"
    printf '  The title screen was drawn at %dx%d, so it will be cropped\n' "$ART_W" "$ART_H"
    printf '  and the menu may be cramped.\n\n'
    printf '  Continue anyway? [y/N] '
    local k=N
    if _tty_raw; then
        IFS= read -r -s -n1 k < /dev/tty || k=N
        _tty_restore
    else
        k=y            # nobody to ask (piped output): carry on
    fi
    printf '\n'
    case $k in
        y|Y) return 0 ;;
        *)   return 1 ;;
    esac
}

# ---- run it -----------------------------------------------------------------
if (( ART_TOO_SMALL )); then
    if ! _confirm_small; then
        printf 'Nothing started.  Run it again in a bigger window if you like.\n'
        exit 0
    fi
fi

trap cleanup EXIT
printf '%s[?25l' "$ESC"          # the cursor stays hidden: this is a game screen
printf '%s[H%s[2J' "$ESC" "$ESC"

# Fade each image through black. Clear between different art files so a
# smaller or transparent image cannot leave the previous image behind.
_intro_fade() {
    local art=$1 direction=$2 a
    local -a levels
    if [[ $direction == in ]]; then levels=(0.25 0.45 0.65 0.82 1)
    else levels=(0.82 0.65 0.45 0.25 0.05); fi
    for a in "${levels[@]}"; do
        _paint_art "$a" "$art"
        sleep 0.04
    done
}
_intro_clear() { printf '%s[0m%s[40m%s[2J%s[H' "$ESC" "$ESC" "$ESC" "$ESC"; }

# Start the theme before the intro cards, so it is already underway when the
# title art fades in. Missing audio remains nonfatal, as elsewhere in the game.
music_play 1.01
if (( WAIT )); then
    if [[ -r $TEAM_ART ]]; then
        _intro_clear
        _paint_art 1 "$TEAM_ART"
        sleep 1.5
        _intro_fade "$TEAM_ART" out
    else
        printf 'title.sh: missing intro art: %s (skipping)\n' "$TEAM_ART" >&2
    fi
    if [[ -r $WARNING_ART ]]; then
        _intro_clear
        _intro_fade "$WARNING_ART" in
        sleep 2
        _intro_fade "$WARNING_ART" out
    else
        printf 'title.sh: missing intro art: %s (skipping)\n' "$WARNING_ART" >&2
    fi
    _intro_clear
    _intro_fade "$TITLE_ART" in
else
    # Capture mode stays immediate and does not wait through startup cards.
    _paint_art 1
fi
_paint_menu
DRAWN_SEL=$SEL

while :; do
    if (( ! WAIT )); then
        # capture mode: nothing to read from, so run New Game through and go
        SEL=0
        (( DRAWN_SEL != SEL )) && { _paint_menu; DRAWN_SEL=$SEL; }
        break
    fi
    _key
    case $REPLY in
        quit) exit 0 ;;
        up)
            # from "nothing selected" the first press lands on the last entry
            if (( SEL < 0 )); then
                SEL=$((${#MENU[@]} - 1))
            elif (( SEL > 0 )); then
                SEL=$((SEL - 1))
            fi
            ;;
        down)
            # from "nothing selected" the first press lands on the first entry;
            # after that it moves one at a time and stops at the bottom
            if (( SEL < 0 )); then
                SEL=0
            elif (( SEL < ${#MENU[@]} - 1 )); then
                SEL=$((SEL + 1))
            fi
            ;;
        space|enter)
            if (( SEL < 0 )); then continue; fi
            music_sfx select2
            case ${MENU[SEL]} in
                new)
                    # DDLC writes a firstrun marker once a run has started, and
                    # its presence is what makes the next New Game skip the name
                    # prompt: the name is already known.  Deleting it is how a
                    # player starts over properly, and that also puts back any
                    # .chr file the story deleted.
                    if firstrun_exists; then
                        PLAYER=$(firstrun_name)
                        [[ -n $PLAYER ]] || PLAYER=${PLAYER_DEFAULT:-Moru}
                    else
                        # No firstrun marker: this is a fresh start, which is
                        # exactly what deleting the marker means.  A fresh start
                        # gets everyone back -- the .chr files the story deleted
                        # are restored from the master copy before anything
                        # reads them.
                        filesystem_restore >/dev/null 2>&1 || true
                        if ! run_name_prompt; then
                            SEL=-1; _paint_all; DRAWN_SEL=$SEL; continue
                        fi
                        firstrun_write
                        firstrun_set_name "$PLAYER"
                    fi
                    # A new playthrough starts without the previous poem's route.
                    poem_clear_result || true
                    _start_game "$SCENE_AFTER"
                    ;;
                load)
                    _tty_raw || continue
                    if pick_load_slot; then
                        LOAD_SLOT=$REPLY
                        LOAD_SCENE=$(save_scene_path "$LOAD_SLOT")
                        LOAD_LINE=$(save_field "$LOAD_SLOT" line)
                        LOAD_NAME=$(save_field "$LOAD_SLOT" name)
                        LOAD_MUSIC=$(save_field "$LOAD_SLOT" music)
                        _tty_restore
                        if [[ -n $LOAD_SCENE && -r $LOAD_SCENE && $LOAD_LINE =~ ^[0-9]+$ ]]; then
                            # the save knows who the player is; the scene must be
                            # handed the same name or the dialogue will not match
                            [[ -n $LOAD_NAME ]] && PLAYER=$LOAD_NAME
                            save_restore_poem "$LOAD_SLOT" || true
                            [[ -n $LOAD_MUSIC ]] && music_play "$LOAD_MUSIC" >/dev/null 2>&1
                            _start_game "$LOAD_SCENE" "$LOAD_LINE" "$LOAD_SLOT"
                        fi
                    else
                        _tty_restore
                    fi
                    SEL=-1; _paint_all; DRAWN_SEL=$SEL
                    ;;
                help)
                    open_help || HELP_FAILED=1
                    ;;
                settings)
                    _tty_raw || continue
                    _settings_open
                    _tty_restore
                    _paint_all; DRAWN_SEL=$SEL
                    ;;
                close)
                    music_sfx_finish
                    exit 0
                    ;;
            esac
            ;;
        *) : ;;
    esac
    # The click belongs to *moving* between entries, not to choosing one, so it
    # sits on the redraw rather than on the space/enter handler.  It also means
    # a press at the top or bottom of the list is silent: the selection did not
    # move, so there is nothing to hear.
    if (( DRAWN_SEL != SEL )); then
        (( SEL >= 0 )) && music_sfx select1
        _paint_menu
        DRAWN_SEL=$SEL
    fi
done

exit 0
