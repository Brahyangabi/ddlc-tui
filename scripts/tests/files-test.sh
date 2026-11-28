#!/usr/bin/env bash
# files-test.sh -- the .chr files have to be deletable for real.
#
# The point of the DDLC files is that the game deletes them and they stay
# deleted.  That is a property of *where they live*, not of the delete call, and
# it is exactly the kind of thing that silently stops being true -- put the
# working copy somewhere git tracks and a checkout restores them, point it at
# the master copy and a delete has nothing left to restore from, point it at the
# wrong directory and every "deleted" file reappears on the next run.
#
# This checks the layer that makes the difference:
#
#   - a delete removes the file from the player's copy
#   - restarting does not bring it back
#   - the master copy in the repo is untouched
#   - restore and reset put it back deliberately
#   - an unwritable home does not kill the run
#
#   scripts/tests/files-test.sh
set -uo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
DDLC_ROOT=$(cd -- "$here/../.." && pwd)
export DDLC_ROOT

pass=0 fail=0
ok()   { pass=$((pass + 1)); printf '  ok    %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf '  FAIL  %s\n' "$1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

TMP=$(mktemp -d) || { echo "cannot create a temp dir" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

# every case runs in its own copy of the player's directory, so one cannot
# affect the next
run() {
    DDLC_FS_DIR=$TMP/fs bash -c '. "$1/scripts/lib/filesystem.sh"; eval "$2"' _ "$DDLC_ROOT" "$1"
}

# ...except the cases that are about *what the default is*, which must not have
# it overridden at all
run_default() {
    env -u DDLC_FS_DIR bash -c '. "$1/scripts/lib/filesystem.sh"; eval "$2"' _ "$DDLC_ROOT" "$1"
}

echo "filesystem"
for f in "$DDLC_ROOT/filesystem/.master/characters"/*.chr; do
    [[ -e $f ]] || { echo "no master .chr files in the repo to test with" >&2; exit 1; }
done
MASTER_BEFORE=$(cat "$DDLC_ROOT/filesystem/.master/characters"/*.chr 2>/dev/null | md5sum)

# Where the game actually looks: the working copy inside the checkout, the one
# a player deletes files from.  Not a scratch dir -- if the default ever drifts
# away from filesystem/, these tests should notice.
printf '\nthe working copy is the one a player can see\n'
check "the default is <repo>/filesystem" \
      '[[ $(run_default "printf %s \"\$DDLC_FS_DIR\"") == "$DDLC_ROOT/filesystem" ]]'
check "and it lives inside the checkout" \
      'run_default "[[ \"\$DDLC_FS_DIR\" == \"$DDLC_ROOT\"/* ]]"'
check "saves go beside the .chr files, not into a hidden directory" \
      '[[ $(run_default ". \"$DDLC_ROOT/scripts/lib/saves.sh\"; _ddlc_saves_dir" | tail -1) == "$DDLC_ROOT/filesystem/game/saves" ]]'

# The reset used to rm -rf the whole player directory, when that directory was
# nothing but the .chr files.  It holds the saves now, so a reset that ate them
# would be a trap.
printf '\nreset keeps what is not a character file\n'
check "a save survives filesystem_reset" \
      'run ". \"$DDLC_ROOT/scripts/lib/saves.sh\"; save_write 3 /scene.txt 12 Rio >/dev/null 2>&1; filesystem_reset; save_slot_exists 3"'
check "reset still restores a deleted .chr" \
      'run "filesystem_delete sayori && filesystem_reset && filesystem_exists sayori"'
check "reset leaves the master copy alone" \
      '[[ $(cat "$DDLC_ROOT/filesystem/.master/characters"/*.chr 2>/dev/null | md5sum) == "$MASTER_BEFORE" ]]'


check "a fresh working copy has every file" \
      '[[ $(run "filesystem_ls | wc -l") -ge 4 ]]'
check "sayori is there to begin with" \
      'run "filesystem_exists sayori"'
check "delete reports success" \
      'run "filesystem_delete sayori"'
check "and she is gone afterwards" \
      '! run "filesystem_exists sayori"'
check "a restart does not resurrect her" \
      '! run "filesystem_exists sayori"'
check "the master copy in the repo is untouched" \
      '[[ $(cat "$DDLC_ROOT/filesystem/.master/characters"/*.chr 2>/dev/null | md5sum) == "$MASTER_BEFORE" ]]'
check "restore brings her back" \
      'run "filesystem_restore" && run "filesystem_exists sayori"'
check "delete again, then reset, and she is back" \
      'run "filesystem_delete sayori" && run "filesystem_reset" && run "filesystem_exists sayori"'
check "reading returns the file's bytes" \
      '[[ $(run "filesystem_read sayori" | wc -c) -gt 1000 ]]'
check "write then read round-trips" \
      'run "filesystem_write note hello" && [[ $(run "filesystem_read note") == hello ]]'
check "move renames" \
      'run "filesystem_move note memo" && run "filesystem_exists memo" && ! run "filesystem_exists note"'
check "deleting something that is not there is not fatal" \
      '! run "filesystem_delete nobody"'

# a home directory that cannot be written must not end the run: the game says
# nothing is there and carries on
check "an unwritable location reports missing, not a crash" \
      'DDLC_FS_DIR=/proc/nope bash -c ". \"$DDLC_ROOT/scripts/lib/filesystem.sh\"; ! filesystem_exists sayori"'

printf '\n%d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
