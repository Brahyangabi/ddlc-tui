#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# filesystem.sh -- the game's own view of disk.
#
# DDLC's .chr files are not props: the game deletes them, and deleting one is
# the story.  So they cannot live in the checkout: the repo is read-only in the
# sense that matters -- `git checkout` brings back anything deleted -- and a
# character file that comes back is not gone.
#
# filesystem/ in the repo is the *master copy*: pristine, versioned, the thing
# you ship.  On first run those files are copied into a working directory that
# belongs to the player, and everything the game does -- look, read, delete --
# happens there.  Deleting sayori.chr removes it from the working copy only, so
# restarting the game does not resurrect her, and `filesystem_reset` does.
#
# The working copy is deliberately outside the repo:
#
#   file                     saved games
#   filesystem/characters    the .chr files, as they are now
#
# DDLC_FS_DIR overrides it.  If nothing can be created, the module says so and
# reports every file as missing rather than failing the run: a scene must not
# die because a save directory is unwritable.
#
# Safe to source more than once.
# ---------------------------------------------------------------------------
[[ -n ${_DDLC_FS_SOURCED:-} ]] && return 0
_DDLC_FS_SOURCED=1

# the pristine copies, and the player's own
_DDLC_FS_MASTER=${DDLC_ROOT:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)}/filesystem
DDLC_FS_DIR=${DDLC_FS_DIR:-${XDG_DATA_HOME:-${HOME:-}/.local/share}/ddlc-tui}

_fs_char_dir() { printf '%s/characters\n' "$DDLC_FS_DIR"; }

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
filesystem_reset() {
    rm -rf -- "$DDLC_FS_DIR" 2>/dev/null
    _ddlc_fs_init
}
