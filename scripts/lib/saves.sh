#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# saves.sh -- the player's save files, and the two things that read them.
#
# A save is a scene and a line: every save file is tiny and human-readable,
#
#   filesystem/game/saves/save-slot-7.txt
#   scene=scripts/scenes/first-scene-act1.txt
#   line=118
#   name=Rio
#   music=1.02
#   when=2026-11-27 21:04:11
#
# and loading one means starting that scene file at that line.  Which is why
# loading "just works": the scene is a straight line of directives, so anything
# before the line -- the background, who is cast, who is hidden, what is playing
# -- happens as fast as the machine can run it, and the game arrives at the
# saved line in exactly the state it was saved in.  No serialising the stage,
# no restore code to get out of step with the renderer.
#
# That fast-forward is invisible: it runs with waits off and the terminal is
# cleared afterwards, so the only thing the player sees is the frame they saved.
#
# The saves live inside the player's working copy, next to the .chr files:
#
#   filesystem/game/saves/     the 56 slots
#   filesystem/game/firstrun   present once a run has been started
#
# Deleting firstrun is the "start over" the story talks about, so it brings the
# name prompt back and puts the .chr files back.
# ---------------------------------------------------------------------------
[[ -n ${_DDLC_SAVES_SOURCED:-} ]] && return 0
_DDLC_SAVES_SOURCED=1
. "$(dirname -- "${BASH_SOURCE[0]}")/poem.sh"

SAVE_SLOTS=56

# the player's files: filesystem.sh owns characters/, the game's own bookkeeping
# lives beside it.  Same override, so a test can point one variable at a scratch
# directory and get a whole clean player.  Resolves through filesystem.sh so the
# two modules can never disagree about where the player's directory is.
_ddlc_game_dir() {
    local base=${DDLC_FS_DIR:-}
    if [[ -z $base ]] && declare -F _fs_char_dir >/dev/null; then
        base=${DDLC_FS_DIR:-$(dirname -- "$(_fs_char_dir)")}
    fi
    [[ -n $base ]] || base=${DDLC_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}/filesystem
    printf '%s/game\n' "$base"
}
_ddlc_saves_dir() { printf '%s/saves\n' "$(_ddlc_game_dir)"; }

firstrun_path() { printf '%s/firstrun\n' "$(_ddlc_game_dir)"; }

# has this player started a run?  The file's content is the run number DDLC
# keeps ("1"); only its presence is load-bearing here.
firstrun_exists() { [[ -f $(firstrun_path) ]]; }

firstrun_write() {
    local d; d=$(_ddlc_game_dir)
    mkdir -p -- "$d" 2>/dev/null || return 1
    printf '1\n' > "$(firstrun_path)" 2>/dev/null || return 1
    return 0
}

# The name that goes with the run.  DDLC keeps its own copy next to firstrun so
# a New Game on a running save comes back as the same protagonist.
firstrun_set_name() {
    local d; d=$(_ddlc_game_dir)
    mkdir -p -- "$d" 2>/dev/null || return 1
    printf '%s\n' "${1-}" > "$d/playername" 2>/dev/null || return 1
}
firstrun_name() {
    local p=$(_ddlc_game_dir)/playername
    [[ -r $p ]] || return 1
    local n; n=$(head -n1 -- "$p" 2>/dev/null)
    printf '%s\n' "$n"
}

# Delete firstrun -- and the .chr files that a run deleted, which is the point:
# "delete the file and you can properly restart with everyone back".  Saves are
# kept: starting over is not the same as throwing away your saves.
firstrun_clear() {
    rm -f -- "$(firstrun_path)" 2>/dev/null
    rm -f -- "$(_ddlc_game_dir)/playername" 2>/dev/null
    if declare -F filesystem_restore >/dev/null; then filesystem_restore >/dev/null 2>&1 || true; fi
    return 0
}

save_slot_path() {
    local n=$1
    [[ $n =~ ^[0-9]+$ ]] || return 1
    (( n >= 1 && n <= SAVE_SLOTS )) || return 1
    printf '%s/save-slot-%d.txt\n' "$(_ddlc_saves_dir)" "$n"
}

save_slot_exists() {
    local p; p=$(save_slot_path "${1:-}") || return 1
    [[ -s $p ]]
}

# save_write SLOT SCENE LINE [NAME] [MUSIC] -> 0 on success
save_write() {
    local slot=$1 scene=$2 line=$3 name=${4-} music=${5-} choice_line=${6-} choice_index=${7-} choice_step=${8-} p dir
    p=$(save_slot_path "$slot") || return 1
    dir=${p%/*}
    mkdir -p -- "$dir" 2>/dev/null || return 1
    {
        printf 'scene=%s\n' "$scene"
        printf 'line=%s\n' "$line"
        printf 'name=%s\n' "$name"
        printf 'music=%s\n' "$music"
        # Inline choice commands share a scene line. Record which branch and
        # command was visible so loading resumes that dialogue, not the menu.
        if [[ $choice_line =~ ^[0-9]+$ && $choice_index =~ ^[0-9]+$ && $choice_step =~ ^[0-9]+$ ]]; then
            printf 'choice_line=%s\nchoice_index=%s\nchoice_step=%s\n' "$choice_line" "$choice_index" "$choice_step"
        fi
        # A save must keep the poem result from that moment, not whichever
        # poem was completed most recently in a different playthrough.
        local girl score
        for girl in sayori natsuki yuri; do
            score=$(poem_result_field "$girl" 2>/dev/null || true)
            printf 'poem_%s=%s\n' "$girl" "$score"
        done
        printf 'when=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
    } > "$p" 2>/dev/null || return 1
    return 0
}

# save_field SLOT KEY -> the value, on stdout
save_field() {
    local p; p=$(save_slot_path "${1:-}") || return 1
    [[ -f $p ]] || return 1
    local k v
    while IFS='=' read -r k v; do
        [[ $k == "${2-}" ]] && { printf '%s\n' "$v"; return 0; }
    done < "$p"
    return 1
}

# Restore the snapshot, or clear it for a save from before any poem (including
# older saves which have no poem fields). Never execute contents of a save file.
save_restore_poem() {
    local slot=$1 s n y
    s=$(save_field "$slot" poem_sayori || true)
    n=$(save_field "$slot" poem_natsuki || true)
    y=$(save_field "$slot" poem_yuri || true)
    if [[ $s =~ ^[0-9]+$ && $n =~ ^[0-9]+$ && $y =~ ^[0-9]+$ ]]; then
        poem_write_result "$s" "$n" "$y"
    else
        poem_clear_result
    fi
}

# The scene path a save points at, resolved for the machine it is read on: an
# absolute path from a checkout somewhere else would fail, so a file name that
# exists in this checkout wins.
save_scene_path() {
    local s; s=$(save_field "${1:-}" scene) || return 1
    [[ -r $s ]] && { printf '%s\n' "$s"; return 0; }
    local alt=${DDLC_ROOT:-}/scripts/scenes/${s##*/}
    if [[ -n ${DDLC_ROOT:-} && -r $alt ]]; then
        printf '%s\n' "$alt"; return 0
    fi
    printf '%s\n' "$s"
}

# ---- the pickers ------------------------------------------------------------
# Both are the same box; only the question, the test and the refusal differ.
# They share the prompt module, so the keys are the keys the name prompt uses.

_save_slot_free() { ! save_slot_exists "$1"; }
_load_slot_filled() { save_slot_exists "$1"; }

# pick_save_slot -> REPLY is the slot number; 1 when cancelled
pick_save_slot() {
    _prompt_ask "What slot to save? (1-56)" 2 "" \
        _save_slot_free "That slot is taken." || return 1
}

# pick_load_slot -> REPLY is the slot number; 1 when cancelled
pick_load_slot() {
    _prompt_ask "What slot to load? (1-56)" 2 "" \
        _load_slot_filled "That slot is empty." || return 1
}
