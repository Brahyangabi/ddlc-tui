#!/usr/bin/env bash
# Shared settings, stored separately from saves and applied in both programs.
SET_TEXT=10 SET_MUSIC=100 SET_SOUND=100 SET_MUTE=0
# The low end allows slower reading; 10% is already a brisk 10ms/character.
_settings_text_delay() {
    if (( SET_TEXT <= 10 )); then TYPE_MS=$(( 20 - SET_TEXT ));
    else TYPE_MS=$(( (100 - SET_TEXT + 9) / 10 )); fi
}
_settings_path() { printf '%s/game/settings' "${DDLC_FS_DIR:-$DDLC_ROOT/filesystem}"; }
_settings_load() {
    local key value path version=0; path=$(_settings_path)
    if [[ -r $path ]]; then
        while IFS='=' read -r key value; do
            [[ $value =~ ^[0-9]{1,3}$ ]] || continue
            value=$((10#$value))
            case $key in
                version) version=$value ;;
                text) (( value <= 100 )) && SET_TEXT=$value ;;
                music) (( value <= 100 )) && SET_MUSIC=$value ;;
                sound) (( value <= 100 )) && SET_SOUND=$value ;;
                mute) (( value <= 1 )) && SET_MUTE=$value ;;
            esac
        done < "$path"
    fi
    # The old untouched default was 88; migrate it to the new default.
    (( version == 0 && SET_TEXT == 88 )) && SET_TEXT=10
    _settings_text_delay
    TYPE_MS=${DDLC_TYPE_MS:-$TYPE_MS}
}
_settings_save() {
    local path tmp; path=$(_settings_path)
    mkdir -p -- "${path%/*}" 2>/dev/null || return 0
    tmp=$(mktemp "${path}.XXXXXX") || return 0
    if printf 'version=1\ntext=%s\nmusic=%s\nsound=%s\nmute=%s\n' "$SET_TEXT" "$SET_MUSIC" "$SET_SOUND" "$SET_MUTE" > "$tmp"; then
        mv -f -- "$tmp" "$path" || rm -f -- "$tmp"
    else rm -f -- "$tmp"; fi
    return 0
}
_settings_load

# Fixed row labels are the only selectable elements; the right column is a
# read-only visualization. Escape/q exits, or stops adjusting a slider first.
SET_SEL=0 SET_EDIT=0
_settings_paint() {
    local w=50 h=13 left top row i label value bar filled out="" line
    (( w > COLS - 2 )) && w=$(( COLS - 2 ))
    (( w < 22 )) && return 0
    (( h > ROWS )) && h=$ROWS
    (( h < 9 )) && return 0
    left=$(( (COLS - w) / 2 + 1 )); top=$(( (ROWS - h) / 2 + 1 ))
    local right=$(( left + 20 )) barw=$(( w - 27 )) step=2
    (( h < 12 )) && step=1
    (( barw > 20 )) && barw=20
    (( barw < 1 )) && barw=1
    for (( row=top; row<top+h; row++ )); do
        out+=$'\e'"[${row};${left}H"$P_BODY$(_p_blank "$w")
    done
    out+=$'\e'"[$(( top + 1 ));$(( left + 2 ))H"$P_BODY$P_TEXT$'\e[1m'Settings$'\e[22m'
    for i in 0 1 2 3; do
        case $i in
            0) label='Text Speed'; value=$SET_TEXT ;;
            1) label='Music Volume'; value=$SET_MUSIC ;;
            2) label='Sound Volume'; value=$SET_SOUND ;;
            3) label='Mute All'; value=$SET_MUTE ;;
        esac
        row=$(( top + 3 + i * step ))
        (( row < top + h - 1 )) || break
        out+=$'\e'"[${row};$(( left + 2 ))H"$P_BODY$P_TEXT
        if (( i == SET_SEL )); then out+=$'\e[1m\e[4m'; fi
        out+="$label"$'\e[22m\e[24m'
        if (( i == 3 )); then
            if (( value )); then line='[X]'; else line='[ ]'; fi
        else
            filled=$(( (value * barw + 50) / 100 ))
            # Build with single-byte placeholders so the width limit below
            # works even when the shell is running in the C/POSIX locale.
            bar=$(_p_blank "$filled"); bar=${bar// /#}
            line=$(_p_blank $(( barw - filled ))); line=${line// /-}
            line="[$bar$line] $(printf '%3d' "$value")%"
            (( i == SET_SEL && SET_EDIT )) && line="${line} *"
        fi
        # At small widths truncate the visualization rather than painting
        # outside the popup; the labels remain the navigable column.
        if (( right < left + w )); then
            line=${line:0:$(( left + w - right ))}
            if (( i != 3 )); then line=${line//\#/█}; line=${line//-/─}; fi
            out+=$'\e'"[${row};${right}H"$P_BODY$P_TEXT"$line"
        fi
    done
    line='Esc: Back'
    out+=$'\e'"[$(( top + h - 1 ));$(( left + 2 ))H"$P_BODY$P_TEXT"${line:0:$(( w - 4 ))}"
    printf '%s\033[0m' "$out"
}
_settings_open() {
    SET_SEL=0 SET_EDIT=0
    printf '%s' "$(_settings_paint)"
    local old value
    while :; do
        _prompt_key || break
        case $REPLY in
            escape) if (( SET_EDIT )); then SET_EDIT=0; else break; fi ;;
            up|down)
                if (( ! SET_EDIT )); then
                    old=$SET_SEL
                    [[ $REPLY == up ]] && (( SET_SEL > 0 )) && SET_SEL=$(( SET_SEL - 1 ))
                    [[ $REPLY == down ]] && (( SET_SEL < 3 )) && SET_SEL=$(( SET_SEL + 1 ))
                    (( old != SET_SEL )) && music_sfx select1
                fi ;;
            left|right)
                if (( SET_EDIT && SET_SEL < 3 )); then
                    local delta=5 var
                    [[ $REPLY == left ]] && delta=-5
                    case $SET_SEL in 0) var=SET_TEXT ;; 1) var=SET_MUSIC ;; 2) var=SET_SOUND ;; esac
                    value=$(( ${!var} + delta )); (( value < 0 )) && value=0; (( value > 100 )) && value=100
                    if (( value != ${!var} )); then
                        printf -v "$var" '%d' "$value"
                        (( SET_SEL == 0 )) && _settings_text_delay
                        (( SET_SEL == 1 )) && _music_set_vol "$MUSIC_VOL"
                        _settings_save
                        music_sfx select1
                    fi
                fi ;;
            space|enter)
                if (( SET_SEL == 3 )); then
                    SET_MUTE=$(( 1 - SET_MUTE ))
                    (( SET_MUTE )) && music_sfx_quit
                    _music_set_vol "$MUSIC_VOL"
                    _settings_save
                else SET_EDIT=$(( 1 - SET_EDIT )); fi
                music_sfx select2 ;;
        esac
        printf '%s' "$(_settings_paint)"
    done
    return 0
}
