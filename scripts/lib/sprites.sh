#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# index.sh -- which .ans files exist, and which character they belong to.
#
# Every sprite lives under sprites/<character>/<variant>.ans, so the directory
# name is the character and the file name is the variant ("3a", "Turnedaway3",
# "happy"...).  Nothing is hardcoded: adding art is adding a file.
#
# Used by scene.sh.  Safe to source more than once.
# ---------------------------------------------------------------------------
[[ -n ${_DDLC_INDEX_SOURCED:-} ]] && return 0
_DDLC_INDEX_SOURCED=1

# DDLC_ROOT is set by whoever sources this; fall back to the repo layout.
: "${DDLC_ROOT:=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}"

_SPRITE_DIR=$DDLC_ROOT/sprites
_BG_DIR=$DDLC_ROOT/bgs

# every variant of a character, one per line: "sayori/3a sayori/3b"
ddlc_variants() {
    local c=$1 p
    [[ -d $_SPRITE_DIR/$c ]] || return 1
    for p in "$_SPRITE_DIR/$c"/*.ans; do
        [[ -e $p ]] || continue
        printf '%s/%s\n' "$c" "$(basename -- "${p%.ans}")"
    done
}

# resolve "sayori" or "sayori/3a" or "3a" to a path.  0 = found (in REPLY),
# 1 = unknown, 2 = ambiguous (REPLY holds the candidates, one per line).
ddlc_resolve_sprite() {
    local want=$1 p hits=()
    [[ -r $want ]] && { REPLY=$want; return 0; }
    want=${want#"$DDLC_ROOT"/sprites/}
    want=${want%.ans}
    while IFS= read -r p; do
        # "character/variant" exactly, a character, or a bare variant
        if [[ $p == "$want" || $p == "$want"/* || ${p##*/} == "$want" ]]; then
            hits+=("$p")
        fi
    done < <(_ddlc_all_variants)
    case ${#hits[@]} in
        0) return 1 ;;
        1) REPLY="$_SPRITE_DIR/${hits[0]}.ans"; return 0 ;;
    esac
    # Several poses of one character: a bare `cast natsuki` must still work.
    # The default is, in order, art named after the character, then a file
    # called default.ans, then the first one alphabetically -- deterministic, so
    # a scene never depends on readdir order.  To choose deliberately, drop a
    # default.ans in the folder (a copy or a symlink to the pose you want).
    local c=${want%%/*} d p
    if [[ $want != */* ]]; then
        for d in "" "/default" "/a" "/1a"; do
            for p in "${hits[@]}"; do
                [[ $p == "$c$d" ]] && { REPLY="$_SPRITE_DIR/${p}.ans"; return 0; }
            done
        done
        # every hit is under the one character, so any of them is *a* default
        local all_same=1
        for p in "${hits[@]}"; do
            [[ ${p%%/*} == "$c" ]] || all_same=0
        done
        if (( all_same )); then
            REPLY="$_SPRITE_DIR/$(printf '%s\n' "${hits[@]}" | sort | head -1).ans"
            return 0
        fi
    fi
    REPLY=$(printf '%s\n' "${hits[@]}")
    return 2
}

_ddlc_all_variants() {
    local c p
    for c in "$_SPRITE_DIR"/*/; do
        [[ -d $c ]] || continue
        c=$(basename -- "$c")
        for p in "$_SPRITE_DIR/$c"/*.ans; do
            [[ -e $p ]] || continue
            printf '%s/%s\n' "$c" "$(basename -- "${p%.ans}")"
        done
    done
}

# list every character that has art
ddlc_characters() {
    local c
    for c in "$_SPRITE_DIR"/*/; do
        [[ -d $c ]] || continue
        basename -- "$c"
    done
}

# A speaker in a script is not always named: DDLC calls Yuri "Girl 1" until the
# protagonist learns her name, and a scene has to say which character that is
# without the display name leaking into the art lookup or the plate.
#
#   Girl 1<yuri> pose yuri2: Welcome to the Literature Club.
#
# The part before '<' is what the plate shows and what the dialogue box is
# labelled with; the part inside the angle brackets is the character.  A scene
# registers the pair once, with an `alias` directive, and every line after that
# can use the display name:
#
#   alias Girl 1 yuri
#
# Safe to call with anything: a name with no alias is its own character, so
# `sayori` and `Sayori` keep working.
declare -A DDLC_ALIAS=()

# ddlc_alias SET DISPLAY CHARACTER
ddlc_alias_set() {
    local display=${1-} who=${2-}
    [[ -n $display && -n $who ]] || return 1
    DDLC_ALIAS[$display]=${who,,}
    return 0
}

# ddlc_alias_of NAME -> the character, resolved through the alias table first.
ddlc_alias_of() {
    local n=${1-}
    [[ -n $n ]] || { printf '%s\n' ""; return 0; }
    if [[ -n ${DDLC_ALIAS[$n]:-} ]]; then printf '%s\n' "${DDLC_ALIAS[$n]}"; return 0; fi
    # case-insensitive fallback, the same way character names are matched
    local k
    for k in "${!DDLC_ALIAS[@]}"; do
        [[ ${k,,} == "${n,,}" ]] && { printf '%s\n' "${DDLC_ALIAS[$k]}"; return 0; }
    done
    printf '%s\n' "$n"
}

# the character a resolved path belongs to
ddlc_character_of() {
    local p=${1%.ans}
    p=${p#"$_SPRITE_DIR/"}
    printf '%s\n' "${p%%/*}"
}

# resolve a background name: a path, or bgs/<name>
ddlc_resolve_bg() {
    local want=$1
    [[ -r $want ]] && { REPLY=$want; return 0; }
    want=${want#"$DDLC_ROOT"/bgs/}
    want=${want%.ans}
    [[ -r $_BG_DIR/$want.ans ]] && { REPLY=$_BG_DIR/$want.ans; return 0; }
    return 1
}

ddlc_backgrounds() {
    local p
    for p in "$_BG_DIR"/*.ans; do
        [[ -e $p ]] || continue
        basename -- "${p%.ans}"
    done
}
