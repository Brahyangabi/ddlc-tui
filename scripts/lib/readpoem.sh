# Poem-reading overlay. Scene scripts reference only filenames in this folder;
# the first line is a playmusic directive, the rest is literal poem text.
READPOEM_LINES=() READPOEM_SCROLL=0
_readpoem_layout() {
    local width=$1 line part split_at i
    (( width < 1 )) && width=1
    READPOEM_WRAPPED=()
    for line in "${READPOEM_LINES[@]}"; do
        # Keep the author's indentation, spacing and stanza breaks. Prefer a
        # word boundary, splitting only words wider than the available page.
        line=${line//$'\t'/    }
        while (( ${#line} > width )); do
            part=${line:0:width}; split_at=0
            for ((i=0; i<width; i++)); do
                [[ ${part:i:1} == ' ' && $i -gt 0 ]] && split_at=$i
            done
            if (( split_at )); then
                READPOEM_WRAPPED+=("${line:0:split_at}")
                line=${line:split_at+1}
            else
                READPOEM_WRAPPED+=("$part"); line=${line:width}
            fi
        done
        READPOEM_WRAPPED+=("$line")
    done
}

_readpoem_paint() {
    local row idx out="" width left content
    _box_geom 0
    width=$BOX_W left=$BOX_L
    content=$((width-6)); (( content < 1 )) && content=1
    _readpoem_layout "$content"
    for ((row=1; row<=ROWS; row++)); do
        out+=$'\e'"[${row};${left}H"$'\e[48;2;255;255;255m'$(_blank "$width")
    done
    for ((row=3; row<=ROWS; row++)); do
        idx=$((READPOEM_SCROLL+row-3))
        (( idx < ${#READPOEM_WRAPPED[@]} )) || break
        out+=$'\e'"[${row};$((left+3))H"$'\e[48;2;255;255;255m\e[38;2;0;0;0m'"${READPOEM_WRAPPED[idx]}"
    done
    printf '%s\033[0m' "$out"
}

_readpoem_blend() {
    local from=$1 to=$2 level
    for level in 0.25 0.50 0.75; do
        LC_ALL=C awk -v ROWS="$ROWS" -v COLS="$COLS" -v LEVEL="$level" \
            -f "$here/lib/fade-overlay.awk" "$from" "$to"
        sleep 0.04
    done
    cat "$to"
}

v_readpoem() {
    local name=${1:-} path header line previous=$MUSIC_NOW changed=0
    local oldframe=${_plan}.poem-old stage=${_plan}.poem-stage page=${_plan}.poem-page
    local oldshown=${D_SHOWN_NEXT:-0} save
    local -a music_args=()
    (( FASTFORWARD )) && return 0
    [[ $name =~ ^[a-zA-Z0-9_-]+(\.txt)?$ ]] || { warn "readpoem: invalid poem filename '$name'"; return 0; }
    [[ $name == *.txt ]] || name+=.txt
    path=$here/lib/poems/$name
    [[ -r $path ]] || { warn "readpoem: cannot read '$name'"; return 0; }
    READPOEM_LINES=() READPOEM_SCROLL=0
    {
        IFS= read -r header || header=""
        header=${header%$'\r'}
        while IFS= read -r line || [[ -n $line ]]; do
            line=${line%$'\r'}
            # Poem content is literal, not terminal control sequences.
            line=${line//$'\e'/}
            # The header separator is not part of the poem's top margin.
            [[ -z $line && ${#READPOEM_LINES[@]} == 0 ]] && continue
            READPOEM_LINES+=("$line")
        done
    } < "$path"
    read -r -a music_args <<< "$header"
    if [[ ${music_args[0]:-} == playmusic && ( ${#music_args[@]} == 2 || ${#music_args[@]} == 4 ) ]] &&
       music_resolve "${music_args[@]:1}"; then
        music_play "${music_args[@]:1}" || warn "readpoem: could not play '$header'"
        [[ $MUSIC_NOW != "$previous" ]] && changed=1
    else
        warn "readpoem: invalid or missing poem music '$header'"
    fi
    music_sfx pageflip
    # Capture a complete stage before and after removing the dialogue, then
    # composite the page over that stage. Both fades retain the actual art.
    BG_CLEAR_NEXT=1; draw > "$oldframe"
    D_SHOWN_NEXT=0 D_SHOWN=0 BG_CLEAR_NEXT=1
    draw > "$stage"
    cat "$stage" > "$page"; _readpoem_paint >> "$page"
    if (( WAIT )) && [[ -t 1 ]]; then
        _readpoem_blend "$oldframe" "$stage"
        _readpoem_blend "$stage" "$page"
        if _tty_raw; then
            save=$STTY_SAVED
            while _prompt_key; do
                case $REPLY in
                    space|enter) break ;;
                    up) (( READPOEM_SCROLL > 0 )) && READPOEM_SCROLL=$((READPOEM_SCROLL-1)) ;;
                    down)
                        _box_geom 0; _readpoem_layout "$((BOX_W-6))"
                        (( READPOEM_SCROLL + ROWS-2 < ${#READPOEM_WRAPPED[@]} )) && READPOEM_SCROLL=$((READPOEM_SCROLL+1)) ;;
                    *) continue ;;
                esac
                _readpoem_paint
            done
            STTY_SAVED=$save; _tty_restore
        fi
    else
        cat "$page"
    fi
    if (( changed )); then
        if [[ -n $previous ]]; then music_play "$previous" || warn "readpoem: could not restore '$previous'"
        else music_fade "$MUSIC_FADE"; music_stop
        fi
    fi
    if (( WAIT )) && [[ -t 1 ]]; then
        # Rebuild the page at its current scroll position; the initial page
        # snapshot is stale if the reader moved through a longer poem.
        cat "$stage" > "$page"; _readpoem_paint >> "$page"
        _readpoem_blend "$page" "$stage"
        # Restore the same dialogue and stage captured before opening the poem.
        if (( oldshown )); then _readpoem_blend "$stage" "$oldframe"; fi
        D_SHOWN_NEXT=$oldshown D_SHOWN=$oldshown
    else
        D_SHOWN_NEXT=$oldshown
        BG_CLEAR_NEXT=1
        draw
    fi
    rm -f "$oldframe" "$stage" "$page"
}
