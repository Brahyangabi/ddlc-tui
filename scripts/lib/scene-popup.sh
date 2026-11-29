# Scene-script popup groups. Each consecutive popup line contributes one field.
SCENE_POPUP_LINES=() SCENE_POPUP_COLORS=() SCENE_POPUP_BUTTONS=() SCENE_POPUP_ACTIONS=()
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
    local width=$1 i word line color chunk
    local -a words=()
    POPUP_WRAPPED=() POPUP_WRAPPED_COLORS=()
    for ((i=0; i<${#SCENE_POPUP_LINES[@]}; i++)); do
        line= color=${SCENE_POPUP_COLORS[i]}
        read -r -a words <<< "${SCENE_POPUP_LINES[i]}"
        for word in "${words[@]}"; do
            while (( ${#word} > width )); do
                if [[ -n $line ]]; then POPUP_WRAPPED+=("$line"); POPUP_WRAPPED_COLORS+=("$color"); line=; fi
                chunk=${word:0:width}; word=${word:width}
                POPUP_WRAPPED+=("$chunk"); POPUP_WRAPPED_COLORS+=("$color")
            done
            if [[ -z $line ]]; then line=$word
            elif (( ${#line} + 1 + ${#word} <= width )); then line+=" $word"
            else POPUP_WRAPPED+=("$line"); POPUP_WRAPPED_COLORS+=("$color"); line=$word
            fi
        done
        [[ -n $line ]] && { POPUP_WRAPPED+=("$line"); POPUP_WRAPPED_COLORS+=("$color"); }
    done
}

_scene_popup_paint() {
    local width=$((COLS - 2)) height top left row i color text col
    (( width > 70 )) && width=70
    (( width < 5 )) && return 0
    _scene_popup_layout $((width - 4))
    height=$(( ${#POPUP_WRAPPED[@]} + 2 ))
    (( ${#SCENE_POPUP_BUTTONS[@]} )) && height=$((height + 2))
    (( height > ROWS )) && height=$ROWS
    top=$(( (ROWS-height)/2+1 )); left=$(( (COLS-width)/2+1 ))
    local fill; printf -v fill '%*s' "$width" ''
    for ((row=top; row<top+height; row++)); do printf '\033[%s;%sH%s%s' "$row" "$left" "$P_BODY" "$fill"; done
    for ((i=0; i<${#POPUP_WRAPPED[@]} && i<height-2; i++)); do
        (( ${#SCENE_POPUP_BUTTONS[@]} && i>=height-4 )) && break
        color=$(_scene_popup_color "${POPUP_WRAPPED_COLORS[i]}")
        printf '\033[%s;%sH%s%s%s' "$((top+1+i))" "$((left+2))" "$P_BODY" "$color" "${POPUP_WRAPPED[i]}"
    done
    if (( ${#SCENE_POPUP_BUTTONS[@]} )); then
        col=$((left+2)); row=$((top+height-2))
        for ((i=0; i<${#SCENE_POPUP_BUTTONS[@]}; i++)); do
            text=" ${SCENE_POPUP_BUTTONS[i]} "
            (( col + ${#text} > left + width - 1 )) && break
            color=$(_scene_popup_color "${SCENE_POPUP_BUTTON_COLORS[i]}")
            printf '\033[%s;%sH%s%s' "$row" "$col" "$P_BODY" "$color"
            (( i == SCENE_POPUP_FOCUS )) && printf '\033[1;4m'
            printf '%s\033[0m' "$text"
            col=$((col+${#text}+2))
        done
    fi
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
    SCENE_POPUP_LINES=() SCENE_POPUP_COLORS=() SCENE_POPUP_BUTTONS=() SCENE_POPUP_ACTIONS=() SCENE_POPUP_BUTTON_COLORS=()
}
