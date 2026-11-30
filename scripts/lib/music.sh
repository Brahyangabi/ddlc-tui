# music.sh -- the soundtrack: one mpv process, driven over its IPC socket.
#
# mpv is the one external thing this project needs, and it earns its place: it
# idles with no video, loops a file forever, and lets a volume be set at any
# moment.  That last one is what makes a fade possible -- a player that cannot
# change volume mid-track can only be cut.
#
# The whole thing is one long-lived mpv process listening on a unix socket, so
# a track change is a volume ramp plus `loadfile`, not a new process.  Nothing
# here blocks except a fade, and a scene only fades when it asks to.
#
#   music_play 1.02        play, no fade-in.  Fades the current track out first
#   music_stop             stop dead, no fade
#   music_fade MS          ramp to silence over MS, keep the player alive
#   music_quit             stop and close the player
#
# Called by scripts/title.sh and scripts/scene.sh -- not meant to be run alone.

MUSIC_DIR=${DDLC_MUSIC_DIR:-$DDLC_ROOT/music}
SND_DIR=${DDLC_SFX_DIR:-$DDLC_ROOT/sfx}
# how long a replaced track takes to disappear.  Override with DDLC_MUSIC_FADE
# (in milliseconds).
MUSIC_FADE=${DDLC_MUSIC_FADE:-1000}
# how many volume steps a fade is made of.  20 steps over a second is smooth
# enough to the ear and cheap enough that the forks do not matter.
MUSIC_STEPS=${DDLC_MUSIC_STEPS:-20}

MUSIC_PID=""
MUSIC_SOCK=""
MUSIC_NOW=""          # the track currently loaded, "" when nothing is playing
MUSIC_VOL=100         # what we last set, so a fade knows where it starts
MUSIC_SENDER=""
MUSIC_WARNED=0

_music_warn() {
    (( MUSIC_WARNED )) && return 0
    MUSIC_WARNED=1
    printf 'music: %s\n' "$1" >&2
}

# Pick the first way of writing to a unix socket this machine has.  All three
# are equivalent; this exists so the project does not need a specific one.
_music_pick_sender() {
    [[ -n $MUSIC_SENDER ]] && return 0
    # python3 first, and not out of sentiment: socat and nc both wait for the
    # socket to close, which mpv never does, so a fade built on them costs a
    # timeout per step.  Python can send and let go.
    if command -v python3 >/dev/null 2>&1; then MUSIC_SENDER=python3; return 0; fi
    if command -v socat >/dev/null 2>&1; then MUSIC_SENDER=socat; return 0; fi
    if command -v nc >/dev/null 2>&1 && nc -h 2>&1 | grep -q -- '-U'; then
        MUSIC_SENDER=nc; return 0
    fi
    return 1
}

# Reuse the player handed over by an exec of scene.sh. The shell keeps the same
# PID across exec, so mpv remains its child and its parent-death protection
# still applies. Consume the internal environment immediately rather than
# leaking it into unrelated child processes.
_music_adopt_handoff() {
    local pid=${_DDLC_HANDOFF_MUSIC_PID:-} sock=${_DDLC_HANDOFF_MUSIC_SOCK:-}
    local track=${_DDLC_HANDOFF_MUSIC_TRACK:-} vol=${_DDLC_HANDOFF_MUSIC_VOL:-}
    unset _DDLC_HANDOFF_MUSIC_PID _DDLC_HANDOFF_MUSIC_SOCK _DDLC_HANDOFF_MUSIC_TRACK _DDLC_HANDOFF_MUSIC_VOL
    [[ $pid =~ ^[0-9]+$ && $vol =~ ^[0-9]+$ && -n $track && -S $sock ]] || return 0
    kill -0 "$pid" 2>/dev/null || return 0
    _music_pick_sender || return 0
    MUSIC_PID=$pid MUSIC_SOCK=$sock MUSIC_NOW=$track MUSIC_VOL=$vol
}
_music_adopt_handoff

# One JSON command to a player socket.  Errors are swallowed: a soundtrack that
# cannot talk to its player must not take the game down with it.
_sock_send() {
    local sock=$1 cmd=$2
    [[ -n $sock && -S $sock ]] || return 0
    case $MUSIC_SENDER in
        # -u is one way: send and leave.  Without it both tools sit there
        # waiting for mpv to hang up, which it does not do between commands.
        socat)   printf '%s\n' "$cmd" | socat -u - "UNIX-CONNECT:$sock" >/dev/null 2>&1 ;;
        nc)      printf '%s\n' "$cmd" | nc -U -q 0 "$sock" >/dev/null 2>&1 ;;
        python3) python3 - "$sock" "$cmd" <<'PY' >/dev/null 2>&1
import socket, sys
# Fire and forget: no wait for a reply.  A fade sends one command per step, and
# waiting on each round trip made a one second fade take four.
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
try:
    s.connect(sys.argv[1]); s.sendall((sys.argv[2] + "\n").encode())
finally:
    s.close()
PY
        ;;
    esac
    return 0
}

# the music player's socket, which is the common case
_music_send() { _sock_send "$MUSIC_SOCK" "$1"; }

# Start the player if it is not already running, and wait for its socket.  mpv
# creates the socket a moment after it starts; sending before that silently
# loses the command, so this waits for the handshake rather than sleeping.
music_start() {
    [[ -n $MUSIC_PID ]] && kill -0 "$MUSIC_PID" 2>/dev/null && return 0
    command -v mpv >/dev/null 2>&1 || { _music_warn "mpv not found -- running without sound"; return 1; }
    _music_pick_sender || { _music_warn "need socat, nc or python3 to talk to mpv -- no sound"; return 1; }
    MUSIC_SOCK=${TMPDIR:-/tmp}/ddlc-mpv-$$.sock
    rm -f "$MUSIC_SOCK"
    # --idle keeps mpv alive with nothing loaded, so the next track is a
    # loadfile rather than a process start.  --loop-file=inf is what makes a
    # track loop cleanly: a seek to the start, not a reload.
    # A killed game must not leave music playing.  setpriv's --pdeathsig tells
    # the kernel to kill the player when this script dies, which covers the one
    # case cleanup cannot: signalled hard.  It is optional -- older util-linux
    # builds lack the flag, and a terminal Ctrl-C is still handled by the trap.
    local pdeath=()
    if command -v setpriv >/dev/null 2>&1 && setpriv --help 2>&1 | grep -q pdeathsig; then
        pdeath=(setpriv --pdeathsig TERM)
    fi
    "${pdeath[@]}" mpv --no-video --no-terminal --really-quiet --audio-display=no \
        --idle=yes --loop-file=inf --input-ipc-server="$MUSIC_SOCK" \
        --volume=100 >/dev/null 2>&1 &
    MUSIC_PID=$!
    local i
    for ((i = 0; i < 200; i++)); do
        [[ -S $MUSIC_SOCK ]] && { MUSIC_VOL=100; return 0; }
        kill -0 "$MUSIC_PID" 2>/dev/null || { _music_warn "mpv exited on startup"; MUSIC_PID=""; return 1; }
        sleep 0.01
    done
    _music_warn "mpv did not open its socket -- no sound"
    return 1
}

# "1.02", "102" and "1.2" all mean the same track.  The names on disk are
# "1.02 Ohayou Sayori!.ogg", so the number is the whole key and the title is
# decoration.
_music_norm() {
    local n=${1:-}
    n=${n%.ogg}
    n=${n%.OGG}
    if [[ $n =~ ^([0-9])\.([0-9]{1,2})$ ]]; then
        printf '%s.%02d' "${BASH_REMATCH[1]}" "$((10#${BASH_REMATCH[2]}))"
        return 0
    fi
    if [[ $n =~ ^([0-9])([0-9]{2})$ ]]; then
        printf '%s.%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
        return 0
    fi
    printf '%s' "$n"
}

# Fill MUSIC_PATH for a track number.  This is why the scenes do not name files:
# the number is stable, the title is not, and the extension could change.
music_resolve() {
    local want f base directory=$MUSIC_DIR track=${1:-} marker=${2:-} variant=${3:-}
    # Saved/handoff identifiers are one string; scene directives use arguments.
    if [[ $track == *' '* && -z $marker ]]; then read -r track marker variant <<< "$track"; fi
    want=$(_music_norm "$track")
    MUSIC_PATH=""
    [[ -n $want ]] || return 1
    if [[ -n $marker || -n $variant ]]; then
        [[ $marker == variant && $variant =~ ^[a-zA-Z0-9_-]+$ ]] || return 1
        directory=$MUSIC_DIR/variants/$variant
    fi
    [[ -d $directory ]] || return 1
    for f in "$directory"/*.ogg "$directory"/*.OGG "$directory"/*.mp3; do
        [[ -f $f ]] || continue
        base=${f##*/}
        base=${base%.*}
        if [[ $base == "$want "* || $base == "$want" ]]; then
            MUSIC_PATH=$f
            return 0
        fi
    done
    return 1
}

_music_set_vol() {
    MUSIC_VOL=$1
    local effective=$(( $1 * ${SET_MUSIC:-100} / 100 ))
    (( ${SET_MUTE:-0} )) && effective=0
    _music_send "{\"command\":[\"set_property\",\"volume\",$effective]}"
}

# Ramp to silence.  Steps are timed against the clock rather than by sleeping a
# fixed amount, so a slow machine drops volume steps instead of taking longer
# than the requested fade.
music_fade() {
    local ms=${1:-$MUSIC_FADE} steps=$MUSIC_STEPS i start now target elapsed initial=$MUSIC_VOL
    [[ -n $MUSIC_NOW ]] || return 0
    (( ms > 0 )) || return 0
    (( steps < 1 )) && steps=1
    _music_now
    start=$MUSIC_CLOCK
    # the ramp starts from wherever the volume actually is, so a fade called
    # twice in a row does not jump back to full first
    for ((i = 1; i <= steps; i++)); do
        target=$(( initial - (initial * i / steps) ))
        _music_set_vol "$target"
        _music_now; elapsed=$(( MUSIC_CLOCK - start ))
        # The clock is in microseconds (EPOCHREALTIME with the point removed),
        # so the schedule is too.  Mixing the two units here made a one second
        # fade finish in 0.4 -- it looked like a speed-up and was a rounding
        # bug.
        local due=$(( ms * 1000 * i / steps ))
        if (( elapsed < due )); then
            sleep "$(awk -v us=$(( due - elapsed )) 'BEGIN{printf "%.3f", us/1000000}')"
        fi
    done
    _music_set_vol 0
}

_music_now() {
    if [[ -n ${EPOCHREALTIME:-} ]]; then MUSIC_CLOCK=${EPOCHREALTIME/./}; else MUSIC_CLOCK=$(date +%s%6N); fi
}

# Play a track.  No fade-in: the volume goes back to full before the new file
# is loaded, so it starts the way a scene expects it to.  If something is
# already playing it fades out first, then this one begins -- a crossfade would
# have the two fighting each other, and DDLC does not do that either.
music_play() {
    local track=${1:-} marker=${2:-} variant=${3:-}
    if [[ $track == *' '* && -z $marker ]]; then read -r track marker variant <<< "$track"; fi
    [[ -n $track ]] || return 0
    if ! music_resolve "$track" "$marker" "$variant"; then
        _music_warn "no track '$track${marker:+ $marker $variant}' in ${MUSIC_DIR}"
        return 1
    fi
    music_start || return 0
    local want=$(_music_norm "$track")
    [[ -n $marker ]] && want+=" variant $variant"
    # asking for the track that is already playing is not a track change
    if [[ $want == "$MUSIC_NOW" && $MUSIC_VOL -gt 0 ]]; then
        return 0
    fi
    if [[ -n $MUSIC_NOW && $MUSIC_VOL -gt 0 ]]; then
        music_fade "$MUSIC_FADE"
        _music_send '{"command":["stop"]}'
    fi
    _music_set_vol 100
    # loop-file is set again per file: mpv keeps it, but a scene file must not
    # depend on that, and a track that plays once and stops would be a bug
    _music_send '{"command":["set_property","loop-file","inf"]}'
    _music_send "{\"command\":[\"loadfile\",\"$MUSIC_PATH\",\"replace\"]}"
    MUSIC_NOW=$want
}

# Stop dead.  No fade, no ramp: this is the verb a scene uses for a hard cut.
music_stop() {
    [[ -n $MUSIC_PID ]] || return 0
    _music_send '{"command":["stop"]}'
    _music_set_vol 100
    MUSIC_NOW=""
}

# ---- sound effects ----------------------------------------------------------
# Sound effects deliberately do NOT go through the music player.  They cannot:
# mpv's loadfile <append-play> only starts a new file when the playlist has no
# current entry (player/command.c: `action.type == LOAD_TYPE_REPLACE ||
# (action.play && !mpctx->playlist->current)`), and the music always has one,
# because it loops.  Appending a cue therefore just queues it, and shuffling the
# queue to force it out stops the music.  That is what the first attempt did:
# music gone, no sound.
#
# So a cue is its own short-lived player.  It shares nothing with the music, so
# it cannot disturb it, and it needs no bookkeeping: the process plays the file
# and exits.  No IPC socket, no sender, no latency.
#
#   music_sfx select1       play sfx/select1.ogg, for its own duration
# Resolved once: this function runs on every arrow key, and a `command -v` fork
# per keypress is exactly the kind of cost that shows up as input lag.
SND_MPV=""
SND_MPV_CHECKED=0
SND_CONFIRM_PID=""
music_sfx() {
    local name=${1:-} path=""
    [[ -n $name ]] || return 0
    (( ${SET_MUTE:-0} )) && return 0
    path=$SND_DIR/${name%.ogg}.ogg
    [[ -r $path ]] || return 0
    # Only if there is a player at all.  A machine with no mpv gets silence, not
    # a stray error per keypress.
    if (( ! SND_MPV_CHECKED )); then
        SND_MPV_CHECKED=1
        SND_MPV=$(command -v mpv 2>/dev/null || true)
    fi
    [[ -n $SND_MPV ]] || return 0
    # --input-terminal=no keeps the cue from reading the keyboard, which would
    # fight the game for key presses.  It matters that this is spelled out: there
    # is no mpv option called "input", so the --input-terminal=no this used to pass was an
    # unknown option, and mpv exits at startup rather than playing anything.
    "$SND_MPV" --no-video --no-terminal --really-quiet --audio-display=no \
        --input-terminal=no --volume="${SET_SOUND:-100}" -- "$path" >/dev/null 2>&1 &
    [[ ${name%.ogg} == select2 ]] && SND_CONFIRM_PID=$!
    # Reap finished cues without waiting on them: each one is a process, and a
    # menu session makes a lot of them.
    _sfx_reap
}

SND_PIDS=()
# A cue is a process, so remember it: a finished one is dropped here, which
# keeps the list from growing for the whole session.
_sfx_reap() {
    local alive=() p
    for p in "${SND_PIDS[@]}"; do
        [[ -n $p ]] || continue
        kill -0 "$p" 2>/dev/null && alive+=("$p")
    done
    alive+=("$!")
    SND_PIDS=("${alive[@]}")
}

# On an immediate scene transition, let the confirmation be heard before
# cleanup kills cue processes. Bound the wait if a player gets stuck.
music_sfx_finish() {
    local i pid=${SND_CONFIRM_PID:-}
    [[ -n $pid ]] || return 0
    for (( i=0; i<100; i++ )); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.01
    done
    SND_CONFIRM_PID=""
    return 0
}

# Any cue still sounding when the game ends goes with it.
music_sfx_quit() {
    local p
    for p in "${SND_PIDS[@]:-}"; do
        [[ -n $p ]] && kill "$p" 2>/dev/null
    done
    SND_PIDS=()
}

# Close the player.  Called from every cleanup path -- an orphaned mpv keeps
# playing after the game exits, which is worse than no music at all.
music_quit() {
    music_sfx_quit
    [[ -n $MUSIC_PID ]] || return 0
    _music_send '{"command":["quit"]}'
    # a player that ignores the polite request does not get to outlive us
    local i
    for ((i = 0; i < 50; i++)); do
        kill -0 "$MUSIC_PID" 2>/dev/null || break
        sleep 0.01
    done
    kill -0 "$MUSIC_PID" 2>/dev/null && kill "$MUSIC_PID" 2>/dev/null
    wait "$MUSIC_PID" 2>/dev/null
    [[ -n $MUSIC_SOCK ]] && rm -f "$MUSIC_SOCK"
    MUSIC_PID=""
    MUSIC_SOCK=""
    MUSIC_NOW=""
}
