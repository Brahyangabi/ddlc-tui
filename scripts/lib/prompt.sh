#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# prompt.sh -- the little modal box the game asks questions with.
#
# One box, used by everything that needs a number and a yes/no: the save and
# load slot pickers, and later Settings.  It is the same furniture as the name
# prompt on the title screen -- pink rules on black, a field you type into --
# but it lives here because scene.sh needs it too, and a scene is not the title
# screen.
#
#   _prompt_ask TITLE MAX DEFAULT
#
# Puts what was typed in REPLY, the field's final state in PROMPT_VALUE, and
# returns 0 for "take this", 1 for "cancelled".  Returns 2 when the number was
# rejected by a validator (see below), so a caller can tell "no" from "not that".
#
# Keys, matching the name prompt:
#   digits      type them; the field holds at most MAX of them
#   up/down     move between the field and the OK / Cancel buttons
#   space/enter take the number when the field has focus; press the focused
#               button when a button has focus
#   right/left  move between OK and Cancel when a button has focus
#   esc, q      cancel
#
# An optional validator makes the box refuse a number instead of accepting it:
#
#   _prompt_ask TITLE MAX DEFAULT VALIDATOR RED_MESSAGE
#
# VALIDATOR is a function name; it is called with the value and returns 0 when
# the value may be taken.  A refusal paints the number red and stays put, which
# is how "that slot is taken" is said without a second dialog.
#
# The box draws itself and puts only its own panel back when it changes, so the
# game behind it is not repainted.  The caller is responsible for the full frame
# afterwards; _prompt_paint and _prompt_erase are exported for that.
# ---------------------------------------------------------------------------
[[ -n ${_DDLC_PROMPT_SOURCED:-} ]] && return 0
_DDLC_PROMPT_SOURCED=1

_ESC=${ESC:-$'\e'}
P_BLACK=$'\e[48;2;0;0;0m'
P_PINK=$'\e[38;2;255;106;193m'
P_WHITE=$'\e[38;2;245;245;245m'
P_DIM=$'\e[38;2;170;170;180m'
P_RED=$'\e[38;2;220;60;60m'
P_REV=$'\e[7m'
P_REVOFF=$'\e[27m'

PROMPT_TITLE=""
PROMPT_VALUE=""
PROMPT_MAX=0
PROMPT_BAD=0        # 1 = the number was refused; the field is drawn in red
PROMPT_MSG=""       # why, shown on the row under the field
PROMPT_FOCUS=0      # 0 = field, 1 = OK, 2 = Cancel
PROMPT_VALIDATOR=""

_p_blank() { local n=${1:-0} out=""; while (( n-- > 0 )); do out+=" "; done; printf '%s' "$out"; }
_p_dash()  { local s; s=$(_p_blank "${1:-0}"); printf '%s' "${s// /-}"; }
_p_cells() {
    local s=${1-} w=0 c i
    for (( i = 0; i < ${#s}; i++ )); do
        c=${s:i:1}
        if [[ $c == [[:ascii:]] ]]; then w=$(( w + 1 )); else w=$(( w + 2 )); fi
    done
    printf '%d' "$w"
}

# _prompt_geom -> P_L P_T P_W P_RULE  (left, top, inner width, the horizontal rule)
# Wide enough for the question and the message, never wider than the screen.
_prompt_geom() {
    local need w
    local rows=7        # rule, question, field, message, buttons, rule... plus air
    w=$(( $(_p_cells "$PROMPT_TITLE") + 6 ))
    need=$(( $(_p_cells "$PROMPT_MSG") + 6 ))
    (( need > w )) && w=$need
    (( w < 38 )) && w=38
    (( w > COLS - 2 )) && w=$(( COLS - 2 ))
    P_W=$(( w - 2 ))
    P_L=$(( (COLS - w) / 2 + 1 ))
    (( P_L < 1 )) && P_L=1
    P_T=$(( (ROWS - rows) / 2 + 1 ))
    (( P_T < 1 )) && P_T=1
    P_RULE=$(_p_dash "$P_W")
}

# the panel, as one string.  Rows, from the top:
#   +--------------+
#   | the question |
#   |              |   <- the field
#   | why not      |   <- only when the number was refused
#   |   OK  Cancel |
#   +--------------+
_prompt_paint() {
    _prompt_geom
    local left=$P_L top=$P_T inner=$P_W out="" row
    local qrow=$(( top + 1 )) frow=$(( top + 2 )) mrow=$(( top + 3 )) brow=$(( top + 4 ))
    local fill; fill=$(_p_blank "$inner")

    # clear the whole panel, so a shortened line leaves nothing behind
    for (( row = top; row <= top + 5; row++ )); do
        out+=$_ESC"[$row;${left}H"$P_BLACK$fill
    done

    out+=$_ESC"[${top};${left}H"$P_BLACK$P_PINK"+$P_RULE+"
    out+=$_ESC"[${qrow};${left}H"$P_BLACK$P_PINK"|"$P_WHITE" "
    out+=$PROMPT_TITLE
    out+=$P_PINK$(_p_blank $(( inner - $(_p_cells "$PROMPT_TITLE") - 1 )))"|"

    # the field: a caret while it has the focus, the number itself in red when
    # it was refused
    local colour=$P_WHITE
    (( PROMPT_BAD )) && colour=$P_RED
    local text=" $PROMPT_VALUE"
    local used; used=$(_p_cells "$text")
    out+=$_ESC"[${frow};${left}H"$P_BLACK$P_PINK"|"$colour"$text"
    if (( PROMPT_FOCUS == 0 )); then
        out+=$P_REV" "$P_REVOFF
    else
        out+=" "
    fi
    used=$(( used + 1 ))
    out+=$P_PINK$(_p_blank $(( inner - used )))"|"

    # the reason, when there is one
    out+=$_ESC"[${mrow};${left}H"$P_BLACK$P_PINK"|"
    if [[ -n $PROMPT_MSG ]]; then
        out+=$P_RED" $PROMPT_MSG"
        out+=$P_PINK$(_p_blank $(( inner - $(_p_cells "$PROMPT_MSG") - 1 )))
    else
        out+=$P_PINK$fill
    fi
    out+=$P_PINK"|"

    # the buttons.  Reverse video marks the focused one -- the same treatment
    # the caret gets, so "where the keyboard is" reads the same way twice.
    out+=$_ESC"[${brow};${left}H"$P_BLACK$P_PINK"|"
    local ok=" OK " cancel=" Cancel "
    local segs=0
    segs=$(( $(_p_cells "$ok") + $(_p_cells "$cancel") ))
    local pad=$(( inner - segs ))
    local lpad=$(( pad / 2 ))
    (( lpad < 1 )) && lpad=1
    out+=$P_PINK$(_p_blank "$lpad")
    if (( PROMPT_FOCUS == 1 )); then out+=$P_REV$P_WHITE"$ok"$P_REVOFF; else out+=$P_DIM"$ok"; fi
    out+="  "
    if (( PROMPT_FOCUS == 2 )); then out+=$P_REV$P_WHITE"$cancel"$P_REVOFF; else out+=$P_DIM"$cancel"; fi
    out+=$P_PINK$(_p_blank $(( inner - lpad - segs - 2 )))"|"

    out+=$_ESC"[${top};${left}H"$P_BLACK$P_PINK"+$P_RULE+"
    out+=$_ESC"[0m"
    printf '%s' "$out"
}

# Wipe the panel: the caller has a frame to repaint under it.
_prompt_erase() {
    _prompt_geom
    local row out=""
    for (( row = P_T; row <= P_T + 5; row++ )); do
        out+=$_ESC"[$row;${P_L}H"$'\e[0m\e[K'
    done
    printf '%s' "$out"
}

_prompt_clear_state() {
    PROMPT_VALUE=""
    PROMPT_BAD=0
    PROMPT_MSG=""
    PROMPT_FOCUS=0
}

# _prompt_key -> sets REPLY, same vocabulary as title.sh's _key
_prompt_key() {
    local k k2 k3
    REPLY=other
    IFS= read -r -s -n1 k < /dev/tty || { REPLY=quit; return 1; }
    case $k in
        '')      REPLY=enter ;;
        ' ')     REPLY=space ;;
        $'\n'|$'\r') REPLY=enter ;;
        $'\e')
            # A bare escape is a cancel; escape, a bracket *or an O*, and a
            # letter is an arrow.  Both introducers are real: terminals in
            # application cursor keys mode send ESC O B for down, and a reader
            # that only knows ESC [ treats that as "escape" -- or, worse,
            # swallows the arrow and does nothing.
            if read -r -s -n1 -t 0.05 k2 < /dev/tty; then :; else REPLY=escape; return 0; fi
            case $k2 in
                '['|O)
                    if read -r -s -n1 -t 0.05 k3 < /dev/tty; then :; else REPLY=other; return 0; fi
                    case $k3 in
                        A) REPLY=up ;; B) REPLY=down ;; C) REPLY=right ;; D) REPLY=left ;;
                        *) REPLY=other ;;
                    esac
                    ;;
                *) REPLY=escape ;;
            esac
            ;;
        q|Q)     REPLY=escape ;;
        *)       REPLY="char:$k" ;;
    esac
}

_prompt_accept() {
    local v=$PROMPT_VALUE
    [[ -n $v ]] || return 1
    if [[ -n $PROMPT_VALIDATOR ]]; then
        if ! "$PROMPT_VALIDATOR" "$v"; then
            PROMPT_BAD=1
            PROMPT_MSG=$PROMPT_REFUSAL
            return 1
        fi
    fi
    REPLY=$v
    if declare -F music_sfx >/dev/null; then music_sfx select2; fi
    return 0
}

# _prompt_ask TITLE MAX DEFAULT [VALIDATOR] [REFUSAL] -> REPLY, 0 take / 1 cancel
_prompt_ask() {
    PROMPT_TITLE=${1-}
    PROMPT_MAX=${2:-2}
    PROMPT_VALUE=${3-}
    PROMPT_VALIDATOR=${4-}
    PROMPT_REFUSAL=${5-}
    # the reason is said when there is one to say: an empty field has not been
    # refused yet, it has just not been filled in
    PROMPT_MSG=""
    PROMPT_BAD=0
    PROMPT_FOCUS=0
    local ch old_focus
    printf '%s' "$(_prompt_paint)"
    while :; do
        old_focus=$PROMPT_FOCUS
        _prompt_key
        case $REPLY in
            escape) return 1 ;;
            up)   PROMPT_FOCUS=0 ;;
            down)
                if (( PROMPT_FOCUS == 0 )); then PROMPT_FOCUS=1; else PROMPT_FOCUS=2; fi
                ;;
            left)
                (( PROMPT_FOCUS == 2 )) && PROMPT_FOCUS=1
                ;;
            right)
                (( PROMPT_FOCUS == 1 )) && PROMPT_FOCUS=2
                ;;
            space|enter)
                if (( PROMPT_FOCUS == 0 )); then
                    _prompt_accept && return 0
                elif (( PROMPT_FOCUS == 1 )); then
                    _prompt_accept && return 0
                else
                    if declare -F music_sfx >/dev/null; then music_sfx select2; fi
                    return 1
                fi
                ;;
            char:*)
                (( PROMPT_FOCUS == 0 )) || continue
                ch=${REPLY#char:}
                if [[ $ch == $'\x7f' || $ch == $'\b' ]]; then
                    (( ${#PROMPT_VALUE} > 0 )) && PROMPT_VALUE=${PROMPT_VALUE%?}
                elif [[ $ch =~ ^[0-9]$ ]] && (( ${#PROMPT_VALUE} < PROMPT_MAX )); then
                    # a new number replaces the red one rather than extending it
                    (( PROMPT_BAD )) && { PROMPT_VALUE=""; PROMPT_BAD=0; PROMPT_MSG=""; }
                    PROMPT_VALUE+=$ch
                fi
                ;;
            *) : ;;
        esac
        if (( old_focus != PROMPT_FOCUS )) && declare -F music_sfx >/dev/null; then
            music_sfx select1
        fi
        printf '%s' "$(_prompt_paint)"
    done
}
