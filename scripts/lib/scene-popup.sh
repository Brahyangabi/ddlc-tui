# Scene-script popup groups. Each consecutive popup line contributes one field.
SCENE_POPUP_LINES=() SCENE_POPUP_COLORS=() SCENE_POPUP_KINDS=() SCENE_POPUP_BUTTONS=() SCENE_POPUP_ACTIONS=()
SCENE_POPUP_ACTIVE=0 SCENE_POPUP_SKIP=0 SCENE_POPUP_FOCUS=0

_scene_popup_color() {
    case ${1,,} in
        black) printf '\033[38;2;0;0;0m' ;; white|'') printf '\033[38;2;255;255;255m' ;;
        red) printf '\033[38;2;255;0;0m' ;; green) printf '\033[38;2;0;128;0m' ;;
        blue) printf '\033[38;2;0;0;255m' ;; pink) printf '\033[38;2;255;105;180m' ;;
        purple) printf '\033[38;2;128;0;128m' ;; yellow) printf '\033[38;2;255;255;0m' ;;
        *) warn "popup: unknown color '$1', using white"; printf '\033[38;2;255;255;255m' ;;
    esac
}

_scene_popup_add() {
    local field=$1 value=$2 color=white button action
    if [[ $value =~ ^(.*)\<([a-zA-Z]+)\>$ ]]; then value=${BASH_REMATCH[1]}; color=${BASH_REMATCH[2],,}; fi
    if (( ! SCENE_POPUP_ACTIVE )); then SCENE_POPUP_SKIP=$FASTFORWARD; fi
    SCENE_POPUP_ACTIVE=1
    case $field in
        title|body)
            SCENE_POPUP_LINES+=("$value")
            SCENE_POPUP_COLORS+=("$color")
            SCENE_POPUP_KINDS+=("$field")
            ;;
        button|buttons)
            # Commas separate choices; each label carries its own action.
            local -a choices=()
            IFS=',' read -r -a choices <<< "$value"
            for button in "${choices[@]}"; do
                button=${button#"${button%%[![:space:]]*}"}; button=${button%"${button##*[![:space:]]}"}
                if [[ $button != *=* ]]; then warn "popup: button needs an action: '$button'"; continue; fi
                action=${button##*=}; button=${button%=*}
                button=${button%"${button##*[![:space:]]}"}; action=${action#"${action%%[![:space:]]*}"}
                [[ -n $button ]] || { warn 'popup: empty button label'; continue; }
                SCENE_POPUP_BUTTONS+=("$button")
                SCENE_POPUP_ACTIONS+=("${action,,}")
                SCENE_POPUP_BUTTON_COLORS+=("$color")
            done
            ;;
        *) warn "popup: unknown field '$field'" ;;
    esac
}
SCENE_POPUP_BUTTON_COLORS=()

# Wrap each title/body independently while keeping its color. Words longer than
# the available width are split rather than running outside the panel.
_scene_popup_layout() {
    local width=$1 i word line color chunk kind have_title=0 have_body=0
    local -a words=()
    POPUP_WRAPPED=() POPUP_WRAPPED_COLORS=() POPUP_WRAPPED_KINDS=()
    # Titles always occupy the top, even when a script lists the body first.
    for kind in title body; do
        for ((i=0; i<${#SCENE_POPUP_LINES[@]}; i++)); do
            [[ ${SCENE_POPUP_KINDS[i]} == "$kind" && -n ${SCENE_POPUP_LINES[i]} ]] || continue
            if [[ $kind == body ]] && (( have_title && ! have_body )); then
                POPUP_WRAPPED+=(""); POPUP_WRAPPED_COLORS+=(white); POPUP_WRAPPED_KINDS+=(gap)
            fi
            [[ $kind == title ]] && have_title=1 || have_body=1
            line= color=${SCENE_POPUP_COLORS[i]}
            read -r -a words <<< "${SCENE_POPUP_LINES[i]}"
            for word in "${words[@]}"; do
                while (( ${#word} > width )); do
                    if [[ -n $line ]]; then POPUP_WRAPPED+=("$line"); POPUP_WRAPPED_COLORS+=("$color"); POPUP_WRAPPED_KINDS+=("$kind"); line=; fi
                    chunk=${word:0:width}; word=${word:width}
                    POPUP_WRAPPED+=("$chunk"); POPUP_WRAPPED_COLORS+=("$color"); POPUP_WRAPPED_KINDS+=("$kind")
                done
                if [[ -z $line ]]; then line=$word
                elif (( ${#line} + 1 + ${#word} <= width )); then line+=" $word"
                else POPUP_WRAPPED+=("$line"); POPUP_WRAPPED_COLORS+=("$color"); POPUP_WRAPPED_KINDS+=("$kind"); line=$word
                fi
            done
            if [[ -n $line ]]; then
                POPUP_WRAPPED+=("$line"); POPUP_WRAPPED_COLORS+=("$color"); POPUP_WRAPPED_KINDS+=("$kind")
            fi
        done
    done
}

_scene_popup_paint() {
    local width=$((COLS - 2)) height top left row i color text col total=0
    local button_width max_button_width button_row=0 focus_row=0 row_start=0 visible_button_rows content_rows
    local -a button_rows=() button_widths=() row_widths=()
    (( width > 70 )) && width=70
    (( width < 5 || ROWS < 4 )) && return 0
    _scene_popup_layout $((width - 4))

    # Pack buttons into centered rows with two extra blank cells between them.
    # On narrow terminals an oversized label is clipped to the usable width.
    max_button_width=$((width - 4))
    for ((i=0; i<${#SCENE_POPUP_BUTTONS[@]}; i++)); do
        button_width=$(( ${#SCENE_POPUP_BUTTONS[i]} + 2 ))
        (( button_width > max_button_width )) && button_width=$max_button_width
        if (( total && total + 2 + button_width > max_button_width )); then
            row_widths+=("$total"); button_row=$((button_row+1)); total=0
        fi
        (( total )) && total=$((total+2))
        total=$((total+button_width))
        button_rows+=("$button_row"); button_widths+=("$button_width")
        (( i == SCENE_POPUP_FOCUS )) && focus_row=$button_row
    done
    (( ${#SCENE_POPUP_BUTTONS[@]} )) && row_widths+=("$total")
    visible_button_rows=${#row_widths[@]}
    # Retain at least the focused button on unusually short terminals.
    (( visible_button_rows > ROWS - 2 )) && visible_button_rows=$((ROWS-2))
    if (( focus_row >= visible_button_rows )); then row_start=$((focus_row-visible_button_rows+1)); fi
    content_rows=${#POPUP_WRAPPED[@]}
    height=$((content_rows + 2 + visible_button_rows))
    (( visible_button_rows && content_rows )) && height=$((height+1))
    (( height > ROWS )) && height=$ROWS
    top=$(( (ROWS-height)/2+1 )); left=$(( (COLS-width)/2+1 ))
    local fill; printf -v fill '%*s' "$width" ''
    for ((row=top; row<top+height; row++)); do printf '\033[%s;%sH%s%s' "$row" "$left" "$P_BODY" "$fill"; done
    local available=$((height-2-visible_button_rows))
    (( visible_button_rows && content_rows && available > 0 )) && available=$((available-1))
    for ((i=0; i<content_rows && i<available; i++)); do
        color=$(_scene_popup_color "${POPUP_WRAPPED_COLORS[i]}")
        col=$((left+2))
        if [[ ${POPUP_WRAPPED_KINDS[i]} == title ]]; then
            col=$((left + (width - ${#POPUP_WRAPPED[i]}) / 2))
        fi
        printf '\033[%s;%sH%s%s%s' "$((top+1+i))" "$col" "$P_BODY" "$color" "${POPUP_WRAPPED[i]}"
    done
    for ((i=0; i<${#SCENE_POPUP_BUTTONS[@]}; i++)); do
        button_row=${button_rows[i]}
        (( button_row < row_start || button_row >= row_start + visible_button_rows )) && continue
        if (( i == 0 || button_rows[i-1] != button_row )); then
            col=$((left + (width-row_widths[button_row])/2))
        fi
        row=$((top+height-1-visible_button_rows+button_row-row_start))
        button_width=${button_widths[i]}
        text=" ${SCENE_POPUP_BUTTONS[i]:0:$((button_width-2))} "
        color=$(_scene_popup_color "${SCENE_POPUP_BUTTON_COLORS[i]}")
        printf '\033[%s;%sH%s%s' "$row" "$col" "$P_BODY" "$color"
        (( i == SCENE_POPUP_FOCUS )) && printf '\033[1;4m'
        printf '%s\033[0m' "$text"
        col=$((col+button_width+2))
    done
    printf '\033[0m'
}

_scene_popup_flush() {
    (( SCENE_POPUP_ACTIVE )) || return 0
    if (( ! SCENE_POPUP_SKIP )); then
        SCENE_POPUP_FOCUS=0
        _scene_popup_paint
        if (( WAIT )) && [[ -t 1 ]] && _tty_raw; then
            while _prompt_key; do
                case $REPLY in
                    left|up) if (( SCENE_POPUP_FOCUS > 0 )); then SCENE_POPUP_FOCUS=$((SCENE_POPUP_FOCUS-1)); music_sfx select1; _scene_popup_paint; fi ;;
                    right|down) if (( SCENE_POPUP_FOCUS+1 < ${#SCENE_POPUP_BUTTONS[@]} )); then SCENE_POPUP_FOCUS=$((SCENE_POPUP_FOCUS+1)); music_sfx select1; _scene_popup_paint; fi ;;
                    space|enter)
                        if (( ${#SCENE_POPUP_BUTTONS[@]} == 0 )) || [[ ${SCENE_POPUP_ACTIONS[SCENE_POPUP_FOCUS]} == close ]]; then
                            music_sfx select2; break
                        fi
                        warn "popup: unsupported button action '${SCENE_POPUP_ACTIONS[SCENE_POPUP_FOCUS]}'"
                        ;;
                esac
            done
            _tty_restore
        fi
        draw
    fi
    SCENE_POPUP_ACTIVE=0 SCENE_POPUP_SKIP=0
    SCENE_POPUP_LINES=() SCENE_POPUP_COLORS=() SCENE_POPUP_KINDS=() SCENE_POPUP_BUTTONS=() SCENE_POPUP_ACTIONS=() SCENE_POPUP_BUTTON_COLORS=()
}
