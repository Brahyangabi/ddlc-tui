#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# filesystem.sh -- the game's own view of disk.
#
# DDLC's .chr files are not props: the game deletes them, and deleting one is
# the story.  So the copy the game deletes cannot be the copy the project ships,
# or there would be nothing to restore from -- and it cannot live somewhere the
# player will not look, because the whole point of firstrun is that you *delete
# it*, from a shell, yourself.
#
# Two directories, both inside filesystem/, one of them yours:
#
#   filesystem/characters/*.chr   the working copy: this is the game's
#   filesystem/game/firstrun      "a run has started" -- delete this to start over
#   filesystem/game/saves/        the 56 slots
#
#   filesystem/.master/characters/*.chr
#                                 the pristine copies.  Nothing in normal play
#                                 writes here; restore and reset read from it.
#
# An earlier version kept the working copy in ~/.local/share/ddlc-tui so that
# `git checkout` could not bring a deleted .chr back.  That was the wrong trade:
# state you cannot find is state you cannot delete, and the saves were invisible
# for exactly that reason.  The working copy is now in the checkout and ignored
# by git (see .gitignore), so a delete really deletes and a save is a file you
# can `ls`.
#
# DDLC_FS_DIR overrides it.  If nothing can be created, the module says so and
# reports every file as missing rather than failing the run: a scene must not
# die because a save directory is unwritable.
#
# Safe to source more than once.
# ---------------------------------------------------------------------------
[[ -n ${_DDLC_FS_SOURCED:-} ]] && return 0
_DDLC_FS_SOURCED=1

_DDLC_ROOT=${DDLC_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}

# The working copy: the files there are the game's, and the player may delete
# them.  Defaults to <repo>/filesystem.
DDLC_FS_DIR=${DDLC_FS_DIR:-$_DDLC_ROOT/filesystem}

# The pristine copies, which a delete never touches.  A test that points
# DDLC_FS_DIR at a scratch directory still restores from the real originals.
_DDLC_FS_MASTER=${DDLC_FS_MASTER:-$_DDLC_ROOT/filesystem/.master}

# where the working copy lived before this moved into the repo
_DDLC_FS_OLD_DIR=${XDG_DATA_HOME:-${HOME:-}/.local/share}/ddlc-tui

_fs_char_dir() { printf '%s/characters\n' "$DDLC_FS_DIR"; }

# A playthrough from before the working copy moved has its .chr files and its
# saves in ~/.local/share/ddlc-tui.  Bring them across once, and only into a
# place that has nothing of its own yet, so this can never overwrite a newer
# playthrough with an older one.
_ddlc_fs_migrate() {
    local old=$_DDLC_FS_OLD_DIR f
    [[ -n $old && $old != "$DDLC_FS_DIR" ]] || return 0
    [[ -d $old ]] || return 0
    for f in "$old/characters"/*.chr; do
        [[ -e $f ]] || continue
        [[ -e $DDLC_FS_DIR/characters/${f##*/} ]] && continue
        [[ -d $DDLC_FS_DIR/characters ]] || mkdir -p -- "$DDLC_FS_DIR/characters" 2>/dev/null
        cp -- "$f" "$DDLC_FS_DIR/characters/${f##*/}" 2>/dev/null
    done
    if [[ -d $old/game && ! -d $DDLC_FS_DIR/game ]]; then
        cp -R -- "$old/game" "$DDLC_FS_DIR/game" 2>/dev/null
    fi
    return 0
}

# The working copy, made on demand.  A new copy is copied from the master, so a
# file deleted in a previous run stays deleted; only `filesystem_reset` brings
# the master back.
_ddlc_fs_init() {
    local dir dst
    [[ -n $DDLC_FS_DIR ]] || return 1
    dir=$(_fs_char_dir)
    if [[ -d $dir ]]; then
        # the directory existing is not enough -- a run that could create the
        # directory but not write into it would look initialised
        [[ -f $dir/.initialised ]] && return 0
    fi
    mkdir -p "$dir" 2>/dev/null || return 1
    if [[ -d $_DDLC_FS_MASTER/characters ]]; then
        for src in "$_DDLC_FS_MASTER/characters"/*.chr; do
            [[ -e $src ]] || continue
            dst=$dir/$(basename -- "$src")
            # never overwrite what is already there: a file deleted on purpose
            # must not come back because the game was restarted
            [[ -e $dst ]] && continue
            cp -- "$src" "$dst" 2>/dev/null || true
        done
    fi
    : > "$dir/.initialised" 2>/dev/null || return 1
    return 0
}

# filesystem_exists NAME -> 0 if the player still has that file.
# NAME is `sayori` or `sayori.chr`.
filesystem_exists() {
    _ddlc_fs_init || return 1
    local n=${1%.chr}
    [[ -f $(_fs_char_dir)/$n.chr ]]
}

# filesystem_path NAME -> the path in the working copy, whether or not it exists
filesystem_path() {
    printf '%s/%s.chr\n' "$(_fs_char_dir)" "${1%.chr}"
}

# filesystem_ls -> one name per line, without the .chr
filesystem_ls() {
    _ddlc_fs_init || return 1
    local p
    for p in "$(_fs_char_dir)"/*.chr; do
        [[ -e $p ]] || continue
        printf '%s\n' "$(basename -- "${p%.chr}")"
    done
}

# filesystem_delete NAME -> 0 if it was there and is now gone.  This is the
# verb the story is made of, so it is not recoverable by restarting.
filesystem_delete() {
    _ddlc_fs_init || return 1
    local p; p=$(filesystem_path "$1")
    [[ -f $p ]] || return 1
    rm -f -- "$p"
}

# filesystem_read NAME -> the file's contents on stdout.  A .chr can be an
# image, audio, or text; this just hands the bytes over.
filesystem_read() {
    _ddlc_fs_init || return 1
    local p; p=$(filesystem_path "$1")
    [[ -f $p ]] || return 1
    cat -- "$p"
}

# filesystem_write NAME [CONTENT] -> put a file there, creating it if needed.
# Content comes from stdin when it is not given.
filesystem_write() {
    _ddlc_fs_init || return 1
    local p; p=$(filesystem_path "$1")
    mkdir -p "$(dirname -- "$p")" 2>/dev/null || return 1
    if (( $# >= 2 )); then printf '%s' "$2" > "$p"; else cat > "$p"; fi
}

# filesystem_move SRC DST
filesystem_move() {
    _ddlc_fs_init || return 1
    local a b; a=$(filesystem_path "$1"); b=$(filesystem_path "$2")
    [[ -f $a ]] || return 1
    mv -- "$a" "$b"
}

# filesystem_restore -- bring back anything deleted, from the master copy.
# Deliberately explicit: nothing in normal play calls this.
filesystem_restore() {
    local dir src dst
    dir=$(_fs_char_dir)
    mkdir -p "$dir" 2>/dev/null || return 1
    [[ -d $_DDLC_FS_MASTER/characters ]] || return 1
    for src in "$_DDLC_FS_MASTER/characters"/*.chr; do
        [[ -e $src ]] || continue
        dst=$dir/$(basename -- "$src")
        [[ -e $dst ]] && continue
        cp -- "$src" "$dst" || return 1
    done
    : > "$dir/.initialised" 2>/dev/null
    return 0
}

# filesystem_reset -- throw the working copy away and start from the master
# again.  The escape hatch after a scene has deleted something on purpose.
#
# Only characters/ is thrown away.  This used to `rm -rf` the whole player
# directory, when that directory was nothing but the .chr files; now it also
# holds the saves and the master copies, and a reset that took your save files
# with it would be a trap.
filesystem_reset() {
    rm -rf -- "$(_fs_char_dir)" 2>/dev/null
    _ddlc_fs_init
}

# Migrate when the module is loaded, not when the working copy is first touched:
# `firstrun_exists` is a plain file test in saves.sh and never calls into this
# file, so a migration that only ran on the first `filesystem_*` call would
# leave an old player with saves in one place and no firstrun in the other.
_ddlc_fs_migrate
