# Adjacent scene `choice` lines form one menu over the current stage.
CHOICE_PENDING=0 CHOICE_SKIP=0 CHOICE_HALT=0 CHOICE_VISIBLE=0
CHOICE_START_LINE=0 CHOICE_TEXT="" CHOICE_HAS_TEXT=0 CHOICE_FOCUS=-1
CHOICE_LABELS=() CHOICE_TARGETS=()

_choice_add() {
    local value=$1 label target
    if (( ! CHOICE_PENDING )); then
        CHOICE_PENDING=1 CHOICE_START_LINE=$ln CHOICE_SKIP=$FASTFORWARD
    fi
    # A save can point into the group: present the entire group in that case.
    (( FASTFORWARD )) || CHOICE_SKIP=0
    if [[ $value =~ ^text:[[:space:]]*(.*)$ ]]; then
        CHOICE_TEXT=${BASH_REMATCH[1]}; CHOICE_HAS_TEXT=1
        return 0
    fi
    if [[ $value != *=* ]]; then warn "choice: expected LABEL=FILE: '$value'"; return 0; fi
    label=${value%%=*}; target=${value#*=}
    label=${label#"${label%%[![:space:]]*}"}; label=${label%"${label##*[![:space:]]}"}
    target=${target#"${target%%[![:space:]]*}"}; target=${target%"${target##*[![:space:]]}"}
    [[ -n $label && -n $target ]] || { warn 'choice: label and target are required'; return 0; }
    CHOICE_LABELS+=("$label"); CHOICE_TARGETS+=("$target")
}

# Paint equal-width one-row choices above the dialogue box. When the available
# height is small the visible window follows the current focus.
_choice_paint() {
    (( CHOICE_VISIBLE )) || return 0
    # draw() builds the dialogue in a subshell, so compute the same geometry
    # here instead of relying on its local assignments.
    _box_geom 0
    local count=${#CHOICE_LABELS[@]} width=32 max_width=$((BOX_W - 4)) area=$((BOX_T - 1))
    local gap=1 shown start=0 height top left i idx label n pad extra color bg out=""
    (( count && max_width >= 5 && area >= 1 )) || return 0
    # All choices have the same fixed width, regardless of their labels. Only
    # reduce it on a narrow terminal so it still fits inside the dialogue box.
    (( width > max_width )) && width=$max_width
    (( area < count * 2 - 1 )) && gap=0
    shown=$(( (area + gap) / (1 + gap) ))
    (( shown > count )) && shown=$count
    (( shown < 1 )) && return 0
    if (( CHOICE_FOCUS >= shown )); then start=$(( CHOICE_FOCUS - shown + 1 )); fi
    height=$(( shown + (shown-1)*gap ))
    top=$(( (area-height)/2+2 ))
    # When the options fill all available rows, keep them above the textbox.
    (( top+height-1 > area )) && top=$(( area-height+1 ))
    left=$(( BOX_L + (BOX_W-width)/2 ))
    for ((i=0; i<shown; i++)); do
        idx=$((start+i)); label=$(_cut "${CHOICE_LABELS[idx]}" "$((width-4))" head)
        n=$(_cells "$label"); pad=$(( (width-n)/2 )); extra=$((width-n-pad))
        bg=$'\e[48;2;255;182;215m'; color=$'\e[38;2;0;0;0m'
        if (( CHOICE_FOCUS == idx )); then
            bg=$'\e[48;2;255;225;238m'; color=$'\e[38;2;190;70;120m'
        fi
        out+=$'\e'"[$((top+i*(gap+1)));${left}H"$bg$color$(_blank "$pad")"$label"$(_blank "$extra")
    done
    printf '%s\033[0m' "$out"
}

_choice_reset() {
    CHOICE_PENDING=0 CHOICE_SKIP=0 CHOICE_VISIBLE=0 CHOICE_START_LINE=0
    CHOICE_TEXT="" CHOICE_HAS_TEXT=0 CHOICE_FOCUS=-1
    CHOICE_LABELS=(); CHOICE_TARGETS=()
}

_choice_flush() {
    (( CHOICE_PENDING )) || return 0
    if (( CHOICE_SKIP )); then _choice_reset; return 0; fi
    if (( ${#CHOICE_LABELS[@]} == 0 )); then
        warn 'choice: no valid options'; _choice_reset; return 0
    fi
    # Saving from the menu must reload the first line of this entire group,
    # not the following line or one individual option.
    local ln=$CHOICE_START_LINE mode=text save target
    CHOICE_VISIBLE=1 CHOICE_FOCUS=-1
    if (( CHOICE_HAS_TEXT )); then D_WHO=""; D_TEXT=$(_expand_names "$CHOICE_TEXT"); D_SLANT=0; fi
    D_SHOWN=1 D_SHOWN_NEXT=1
    _box_geom 0
    draw
    if (( ! WAIT )) || [[ ! -t 1 ]] || ! _tty_raw; then
        # A noninteractive capture shows the choices, but never silently picks
        # an option or runs past a decision the player hasn't made.
        CHOICE_HALT=1
        _choice_reset
        return 0
    fi
    save=$STTY_SAVED
    while _prompt_key; do
        case $mode:$REPLY in
            text:up)
                mode=choices; CHOICE_FOCUS=$((${#CHOICE_LABELS[@]}-1)); music_sfx select1; draw ;;
            text:down)
                mode=buttons; music_sfx select1 ;;
            choices:up)
                if (( CHOICE_FOCUS > 0 )); then CHOICE_FOCUS=$((CHOICE_FOCUS-1)); music_sfx select1; draw; fi ;;
            choices:down)
                if (( CHOICE_FOCUS + 1 < ${#CHOICE_LABELS[@]} )); then
                    CHOICE_FOCUS=$((CHOICE_FOCUS+1)); music_sfx select1; draw
                else mode=buttons; CHOICE_FOCUS=-1; music_sfx select1; draw
                fi ;;
            choices:escape)
                mode=text; CHOICE_FOCUS=-1; draw ;;
            choices:space|choices:enter)
                target=${CHOICE_TARGETS[CHOICE_FOCUS]}
                music_sfx select2
                if [[ -r $target || -r $here/scenes/$target ]]; then
                    v_next "$target"
                    ROUTE_HANDOFF=1
                    break
                fi
                warn "choice: scene '$target' is not available yet"
                _notify 'That scene is not available yet.'
                draw
                ;;
            text:escape) : ;; # never leave a decision merely by pressing Escape
        esac
        if [[ $mode == buttons ]]; then
            CHOICE_FOCUS=-1
            BUTTON_SEL=0
            _button_menu 1
            if [[ $BUTTON_MENU_RESULT == choices ]]; then
                mode=choices; CHOICE_FOCUS=$((${#CHOICE_LABELS[@]}-1))
            else mode=text; CHOICE_FOCUS=-1
            fi
            # Button and modal menus restore the original terminal mode.
            _tty_raw || break
            save=$STTY_SAVED
            draw
        fi
    done
    STTY_SAVED=$save
    _tty_restore
    _choice_reset
}
