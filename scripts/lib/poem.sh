#!/usr/bin/env bash
# The most recently completed Act 1 poem, shared across scene execs.
# Scores are per poem, not cumulative across days. Save slots snapshot this file.
[[ -n ${_DDLC_POEM_SOURCED:-} ]] && return 0
_DDLC_POEM_SOURCED=1

poem_result_path() { printf '%s/poem-act1.txt\n' "$(_ddlc_game_dir)"; }

# Ties resolve in the stable order Sayori, Natsuki, Yuri for now.
poem_winner() {
    local s=$1 n=$2 y=$3 winner=sayori best=$1
    if (( n > best )); then winner=natsuki; best=$n; fi
    if (( y > best )); then winner=yuri; fi
    printf '%s\n' "$winner"
}

poem_write_result() {
    local s=$1 n=$2 y=$3 dir path tmp winner
    [[ $s =~ ^[0-9]+$ && $n =~ ^[0-9]+$ && $y =~ ^[0-9]+$ ]] || return 1
    s=$((10#$s)); n=$((10#$n)); y=$((10#$y))
    dir=$(_ddlc_game_dir); path=$(poem_result_path)
    mkdir -p -- "$dir" || return 1
    tmp=$(mktemp "$dir/.poem.XXXXXX") || return 1
    winner=$(poem_winner "$s" "$n" "$y")
    if ! printf 'sayori=%s\nnatsuki=%s\nyuri=%s\nwinner=%s\n' "$s" "$n" "$y" "$winner" > "$tmp" || ! mv -f -- "$tmp" "$path"; then
        rm -f -- "$tmp"
        return 1
    fi
}

poem_result_field() {
    local key=$1 k v path
    path=$(poem_result_path)
    [[ -r $path ]] || return 1
    while IFS='=' read -r k v; do
        [[ $k == "$key" ]] && { printf '%s\n' "$v"; return 0; }
    done < "$path"
    return 1
}

poem_clear_result() { rm -f -- "$(poem_result_path)"; }
