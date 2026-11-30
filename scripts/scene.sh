#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# scene.sh -- run a DDLC scene script in the terminal.
#
#   scripts/scene.sh scripts/scenes/act1.txt
#   scripts/scene.sh --no-wait scripts/scenes/act1.txt   # do not stop per line
#   scripts/scene.sh --verbs              # what a scene file can say
#
# Design: the screen is a *state* -- a background plus a set of characters,
# each with a position, a scale and an alpha.  Every directive either changes
# that state (and the runtime animates the difference) or is a named action for
# something a state change cannot express.  Nothing here knows about any
# particular scene, character or line of dialogue, which is the point.
#
#   bg clubroom
#   cast natsuki yuri          # auto-laid-out: DDLC puts a pair left and right
#   natsuki: Hey! What's your problem?
#   cast yuri natsuki          # they swap sides -- both slide
#   intrude monika left        # in from off-screen left, beat, back out
#   leave natsuki
# ---------------------------------------------------------------------------
set -uo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# DDLC_ROOT is where art, music and sfx live.  It defaults to this checkout, and
# can point somewhere else -- the art for a scene can be kept in a separate tree
# without copying it into the repo.
DDLC_ROOT=${DDLC_ROOT:-$(cd -- "$here/.." && pwd)}
export DDLC_ROOT
. "$here/lib/sprites.sh"
. "$here/lib/stage.sh"
# music's own complaint goes through the scene's warning queue: it is printed
# while a frame is on screen, and a line of stderr at that moment lands in the
# middle of the picture
_scene_no_music() { if typeset -f warn >/dev/null; then warn "$1"; else printf 'music: %s\n' "$1" >&2; fi; }
. "$here/lib/music.sh"
if typeset -f _music_warn >/dev/null; then _music_warn() { _scene_no_music "$1"; }; fi
. "$here/lib/filesystem.sh"
. "$here/lib/saves.sh"
. "$here/lib/prompt.sh"
. "$here/lib/settings.sh"
. "$here/lib/scene-popup.sh"
. "$here/lib/scene-choice.sh"

ESC=$'\e'
die()  { printf 'scene.sh: %s\n' "$1" >&2; exit "${2:-1}"; }
# A missing piece of art is a warning, not a failure: the script is written
# before the files are all there.  Say it once so it is not silently wrong --
# but not over the art.  While the screen is being animated stderr shares the
# terminal with the frame, so a warning written mid-scene lands across the
# picture; they are collected and printed on the way out instead.
WARNINGS=()
warn() {
    if [[ -t 1 ]]; then WARNINGS+=("$1"); else printf 'scene.sh: %s\n' "$1" >&2; fi
}

# ---- options ---------------------------------------------------------------
SCENE=""
FPS=60
FRAMES=6
MOVE_MS=240
APPEAR_MS=160
BG_FADE_MS=700   # how long a background takes to cross-fade into the next one
SCENE_FADE_MS=1000  # the black the stage goes through between scenes
COLS=0
ROWS=0
SCENE_START=0   # skip everything before this line: how a load starts mid-scene
FASTFORWARD=0   # set while a load replays the script with the screen held still
SAVE_SLOT=""    # the slot this run was loaded from, so Save can default to it
WAIT=1          # dialogue waits for space/enter; --no-wait plays it through
STTY_SAVED=""   # the terminal's original mode, restored on the way out
while (($#)); do
    case $1 in
        --verbs) VERBS=1; shift ;;
        --fps) FPS=${2?}; shift 2 ;;
        --frames) FRAMES=${2?}; shift 2 ;;
        --move-ms) MOVE_MS=${2?}; shift 2 ;;
        --appear-ms) APPEAR_MS=${2?}; shift 2 ;;
        --no-wait) WAIT=0; shift ;;
        --player) PLAYER_NAME=${2?}; shift 2 ;;
        --cols) COLS=${2?}; shift 2 ;;
        --rows) ROWS=${2?}; shift 2 ;;
        --from-line) SCENE_START=${2?}; shift 2 ;;
        --save-slot) SAVE_SLOT=${2?}; shift 2 ;;
        -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        -*) die "unknown option: $1" ;;
        *) SCENE=$1; shift ;;
    esac
done

if [[ -n ${VERBS:-} ]]; then
    cat <<'EOF'
scene.sh vocabulary -- a scene file is one directive per line
(# starts a comment, blank lines are ignored)

  bg NAME                 background, or `bg none`; during a cutscene, queue it
  cutscene NAME           clear the cast and fade in cutscenes/NAME/1.ans
  cutscene progress       crossfade to the next frame over about 0.25 seconds
  cutscene end            fade to the previous or queued background
  cast CHAR ...           who is on screen, left to right.  Positions follow
                          the count, the way DDLC does it:
                            1 -> centre   2 -> left, right
                            3 -> left, centre, right   4 -> spread
                          Characters already on screen slide to their new
                          spot; new ones fade in; dropped ones fade out.
  place CHAR POS          pin one character down: 1..4 slot, or
                          farleft/left/midleft/center/midright/right/farright,
                          or a 0..1 fraction of the screen
  appear CHAR [POS]       fade in where she is (or at POS)
  leave CHAR              fade out where she is
  enter CHAR SIDE         slide in from an edge (left/right) to the nearest
                          spot where her whole body fits without overlapping
                          anyone; she leaves the way she came by default
  intrude CHAR SIDE       enter, hold a beat, exit -- DDLC's "peak in"
  CHAR behind CHAR        slide slightly left and behind another character
  stopintrude CHAR [SIDE] the exit half alone: she is already on screen from an
                          earlier enter, and now slides away.  Use this when
                          she has dialogue while she is there.
  exit CHAR [SIDE]        slide out; defaults to the edge she came in by
  move CHAR POS           slide to POS (same values as place)
  say CHAR: TEXT          dialogue -- she grows to full size, everyone else
                          settles to idle; waits for space/enter
  text TEXT               narration -- also waits
  pause MS                wait
  poem act1               choose 20 words and save their Act 1 poem scores
  route CHAR FILE         jump to FILE if CHAR won the most recent poem
  playmusic NN            start a track: NN is the number in the music folder,
                          so playmusic 1.02 plays "1.02 Ohayou Sayori!.ogg".
                          Anything already playing fades out first, then the
                          new track starts without a fade-in.  It loops.
  fadeoutmusic [MS]       fade music out and stop (default 500 milliseconds)
  continuemusic           keep the current track playing across the next scene
  popup title: TEXT<color> popup title; consecutive popup lines form one modal
  popup body: TEXT<color>  popup body text (title and body are optional)
  popup buttons: OK=close<white>  close with Space/Enter
  choice text: QUESTION   text shown in the dialogue box
  choice LABEL=_command_ _command_   selectable sequence of scene commands
  stopmusic               stop the music dead, no fade
  unhide CHAR ...         bring her back, fading in where she was.
  cast none               empty the stage (same as clear, reads better in a script)
  hide CHAR ...           take her off the stage but keep her able to talk.
                          Use it for a voice from another room: `hide sayori`
                          then `sayori: ...` shows her real name over an empty
                          room.  Pair it with `veil` when she has not been
                          introduced yet.  `cast`/`appear` bring her back.
  veil CHAR ...           she speaks as ??? until introduced.  Put this at the
                          top of the scene (or before she first talks).
  unveil CHAR ...         show her real name in the dialogue box from here on
  pose CHAR POSE          swap her art in place, without moving her.  POSE is a
                          file in her sprite folder.  Also writable inline:
                            natsuki pose HandsOnWaist2
                            natsuki pose y18 monika pose mon7
                            natsuki pose HandsOnWaist2: It's not like I made
                          the second one changes pose and says the line in the
                          same breath, which is how DDLC does it.
  jump CHAR [MS]          a quick hop: up and back down, once
  files [op ARG]          the player's own files: no args lists them.
                          `files delete sayori`, `files restore` (bring back
                          everything deleted), `files reset` (start over).
                          These live in a working copy outside the repo, so a
                          deleted .chr stays deleted across restarts.
  ifnot FILE DIRECTIVE    run DIRECTIVE only if FILE is gone -- the other way
  ifexists FILE DIRECTIVE ...; same, only if it is still there
  read FILE               read a .chr: notes page in the dialogue box, a
                          recording plays, a picture says what it is
  next FILE               fade to black and continue in another scene file
                          (`next second-scene-act1.txt`, or a path)
  sayori hide: TEXT       she says it and is gone -- the line stays on screen
                          while she leaves.  Also `pose X hide: TEXT`.
  sayori pose X jumps: T  a hop, then the line.  The word after the pose is a
                          motion; without one the pose is applied silently.
  (the player is `mc: ...`; scene.sh --player NAME sets what the box shows)
  clear                   empty the screen (characters leave)
  allhide                 clear characters but keep the background
  scale CHAR N            draw CHAR at N times her art size (or N%).
                          Optional: without it every sprite is drawn 1:1, so
                          art exported at a bigger size looks bigger.
EOF
    exit 0
fi

[[ -n $SCENE ]] || die "no scene file given (try --verbs)"
[[ -r $SCENE ]] || die "cannot read scene: $SCENE"
# Inline choice-save metadata is consumed only during this load, never when
# the slot is merely the default for later saves or a subsequent scene.
CHOICE_RESUME_PENDING=0
[[ -n $SAVE_SLOT && $SCENE_START != 0 ]] && CHOICE_RESUME_PENDING=1
if (( CHOICE_RESUME_PENDING )); then
    CHOICE_RESUME_LINE=$(save_field "$SAVE_SLOT" choice_line || true)
    CHOICE_RESUME_INDEX=$(save_field "$SAVE_SLOT" choice_index || true)
    CHOICE_RESUME_STEP=$(save_field "$SAVE_SLOT" choice_step || true)
fi
[[ $SCENE_START =~ ^[0-9]+$ ]] || die "invalid saved line: $SCENE_START"
SCENE_START=$((10#$SCENE_START))
if (( SCENE_START )); then
    # Count the final line even when the author omitted its trailing newline.
    _scene_lines=$(awk 'END { print NR }' "$SCENE")
    (( SCENE_START <= _scene_lines )) || die "saved line $SCENE_START is beyond the end of '$SCENE' ($_scene_lines lines); the scene may have changed since the save"
fi

# ---- terminal size ---------------------------------------------------------
if ((COLS == 0)); then
    COLS=$(tput cols 2>/dev/null || true)
    [[ $COLS =~ ^[0-9]+$ ]] && ((COLS > 0)) || COLS=${COLUMNS:-80}
fi
if ((ROWS == 0)); then
    ROWS=$(tput lines 2>/dev/null || true)
    [[ $ROWS =~ ^[0-9]+$ ]] && ((ROWS > 0)) || ROWS=${LINES:-24}
fi

# ---- the state -------------------------------------------------------------
# Keyed by character name: a character is on screen or she is not, and there is
# at most one of each.  A_POS is her *target* left-edge fraction, S_POS the
# value the current animation started from; the tween walks between them.
BG=""
CUTSCENE_NAME="" CUTSCENE_FRAME=0 CUTSCENE_RETURN_BG="" BG_CLEAR_NEXT=0
BG_FROM=""          # the background being faded out from, if any
BG_LAYER=""         # the exact bytes draw() should use for the stage
BG_LAYER_SET=0      # ...and whether that empty string means "blank stage".
                    # During a fade the middle of the transition really is a
                    # blank layer; without this flag an empty BG_LAYER reads as
                    # "not set", draw() falls back to the cache, and the old
                    # room flashes back at the darkest point of the fade.
declare -A A_VAR=() A_POS=() A_ALPHA=() A_SCALE=()
# Optional explicit depth relationships for overlapping characters.
declare -A BEHIND=()
# characters taken off stage by `hide`: still able to talk, not drawn
declare -A HIDDEN=()
# a pose asked for while she was off stage, applied when she walks on
declare -A PENDING_POSE=()
# the pose from a "<char> pose X: line" directive, consumed by the next show_line
SAY_POSE="" SAY_POSE_NEXT=""
# `sayori hide: ...` -- she is gone the moment the line lands
SAY_HIDE=""
# `pose X jumps: ...` -- a one-shot hop, played before the line is typed
MOTION="" MOTION_NEXT=""
# set by _speaker when it repainted, so show_line knows whether a pose change
# still needs one
SPOKE_DREW=0
# art is not all drawn at the same size (sayori is 125 cells wide, natsuki 75),
# so a character can have a base scale that applies to every appearance.  Keyed
# by character name; a missing key means 1.
declare -A BASE_SCALE=() ENTER_SIDE=() ENTER_POS=()
# Per-intruder offsets applied to other characters, keyed by intruder|actor.
declare -A INTRUDE_DELTA=()
declare -A S_POS=() S_ALPHA=() S_SCALE=()
declare -A T_POS=() T_ALPHA=() T_SCALE=()
# a temporary vertical offset in rows, for a hop.  Not animation state: it is
# cleared as soon as the hop is over.
declare -A A_BOB=()
SEAT=0            # bumped on every cast, so drawing order is stable
# DDLC shrinks whoever is not talking: she keeps her idle size, and steps forward
# a little when she has the floor.  A_SCALE is 1 for the one speaking and
# SPEAK_IDLE for the rest.
SPEAK_IDLE=0.94

WHO_SPEAKS=""     # the character holding the floor, or "" for narration
# the dialogue currently showing.  Kept as state, not just printed once, because
# every animation redraws the scene and must paint the box back over the top.
D_WHO="" D_TEXT="" D_SHOWN=0 D_SLANT=0
# what the player is called.  A scene says `mc: ...` and the box shows whatever
# was typed on the title screen; without a title screen it stays "MC".
# (set by --player during option parsing, so the default here must not clobber it)
PLAYER_NAME=${PLAYER_NAME:-${DDLC_PLAYER_NAME:-MC}}

# ---- utf-8: a sprite's width in cells -------------------------------------
# bash counts bytes; the renderer needs cells.  Glyphs in these .ans files are
# 3-byte braille, so cells = bytes/3, computed once per variant.
declare -A WIDTH=() HEIGHT=() FILE_H=() INK_L=() INK_R=() INK_T=() INK_B=() FILE_W=()
# the middle of her body, per variant, for keeping poses aligned
declare -A BODY_C=()
# measure once per (file, scale) and remember it
# widths and heights are at scale 1; these apply the character's base scale
# the ink width of a sprite at its base scale -- this is what the layout packs,
# because it is what the viewer sees
sprite_width() {   # sprite_width VARIANT [CHAR]
    local v=$1 c=${2:-}
    [[ -n ${WIDTH[$v]:-} ]] || _measure "$v"
    local sc=1
    [[ -n $c && -n ${BASE_SCALE[$c]:-} ]] && sc=${BASE_SCALE[$c]}
    # Layout uses the pose's *canvas*, not its ink.  Ink is what she happens to
    # have drawn on this frame -- an arm out, a wider skirt -- and centring on
    # that slides her body sideways when she changes pose.  The canvas is the
    # same for every pose of a character, so she stays put.
    local w=${FILE_W[$v]:-${WIDTH[$v]}}
    awk -v w="$w" -v s="$sc" 'BEGIN{printf "%d\n", w * s + 0.5}'
}

# Where the character actually stands, as a column in the file: the middle of the
# dense part of her ink, not of the whole silhouette.  A raised arm or an
# outstretched hand widens the silhouette but does not move her, so aligning on
# the silhouette's centre makes her drift between poses -- Sayori's 3a sits three
# cells left of every other pose.  This finds the widest band of columns that all
# carry a real amount of ink and calls its middle her body.
body_centre() {   # body_centre VARIANT -> column, 1-based
    local v=$1
    [[ -n ${BODY_C[$v]:-} ]] && { printf '%s\n' "${BODY_C[$v]}"; return 0; }
    BODY_C[$v]=$(LC_ALL=C awk -f "$here/lib/body.awk" "$v")
    printf '%s\n' "${BODY_C[$v]}"
}
# the file's height at that scale, for standing her on the floor
sprite_file_height() {
    local v=$1 c=${2:-} sc=1
    [[ -n ${FILE_H[$v]:-} ]] || _measure "$v"
    [[ -n $c && -n ${BASE_SCALE[$c]:-} ]] && sc=${BASE_SCALE[$c]}
    awk -v h="${FILE_H[$v]}" -v s="$sc" 'BEGIN{printf "%d\n", h * s + 0.5}'
}
sprite_height() {
    local v=$1 c=${2:-}
    [[ -n ${HEIGHT[$v]:-} ]] || _measure "$v"
    local sc=1
    [[ -n $c && -n ${BASE_SCALE[$c]:-} ]] && sc=${BASE_SCALE[$c]}
    awk -v h="${HEIGHT[$v]}" -v s="$sc" 'BEGIN{printf "%d\n", h * s + 0.5}'
}
# The numbers that matter are the sprite's *ink*, not its file: these files are
# mostly black padding (natsuki's art is 41 cells wide inside a 75-cell file),
# and a layout that uses the file width thinks every sprite is nearly twice the
# size it looks.  So measure the ink box and remember where it sits inside the
# file, which is what lets a placement line up with the character instead of
# with her padding.
_measure() {
    local a b c d w h
    read -r a b c d w h <<< "$(LC_ALL=C awk -f "$here/lib/measure.awk" "$1")"
    INK_L[$1]=$a; INK_R[$1]=$b; INK_T[$1]=$c; INK_B[$1]=$d
    WIDTH[$1]=$w; HEIGHT[$1]=$h; FILE_H[$1]=$(awk 'END{print NR+0}' "$1")
    # the file's own size, needed to keep the mapping honest when scaling
    FILE_W[$1]=$(awk 'BEGIN{m=0} {n=split($0,seg,sprintf("%c",27)); for(k=2;k<=n;k++){s=seg[k];h=index(s,"m"); if(h==0)continue; g=substr(s,h+1); m+=length(g)/3}} END{print m/NR+0.5}' "$1")
}

# ---- drawing ---------------------------------------------------------------
_plan=""

# Draw the current state.  The plan file lists the layers in draw order, and the
# renderer composites them into one frame -- one write per frame, like
# appear.sh, so a busy scene costs the same as a quiet one.
# The background is the same bytes every frame, and at 197x55 it is the single
# most expensive thing here to parse and emit: it is dithered, so almost every
# cell carries its own colour escape.  Rendering it once per scene and replaying
# the stored bytes is what makes a tween affordable.
_bg_key() { printf '%s|%s|%s|%s|%s' "$BG" "$COLS" "$ROWS" "$DDLC_ROOT" "$CUTSCENE_NAME"; }

_bg_render() {
    local cache=$_plan.bg
    local key; key=$(_bg_key)
    if [[ -f $cache && $(cat "$cache.key" 2>/dev/null) == "$key" ]] && [[ -s $cache ]]; then
        return 0
    fi
    local bplan=$_plan.bgplan
    if [[ -n $CUTSCENE_NAME ]]; then
        # Like title art, cutscenes are full-screen sprites with no color key.
        printf 'sp 1 title 1 1 1 1\n' > "$bplan"
    else
        printf 'bg 1\n' > "$bplan"
    fi
    LC_ALL=C awk -v PLAN="$bplan" -v TCOLS="$COLS" -v TROWS="$ROWS" \
        -v HASKEY=0 -v KEYFLOOD=0 -f "$here/lib/render.awk" "$bplan" "$BG" > "$cache"
    printf '%s' "$key" > "$cache.key"
}

draw() {
    # Replaying a script to reach a saved line is not something the player
    # should watch: every frame in the run-up is thrown away.
    (( FASTFORWARD )) && return 0
    # D_SHOWN is "is the box part of this frame", not "has a line ever been
    # said".  It has to be decided per frame: a line with no speaker draws no
    # box, and anything else that hangs off the box -- the button strip -- has
    # to know that.  Leaving it set once a line had been spoken made the strip
    # paint over full-screen art during the opening.
    D_SHOWN=${D_SHOWN_NEXT:-0}
    local f plan=$_plan name x y w
    : > "$plan"
    files=()
    if [[ -n $BG ]]; then
        _bg_render
    fi
    # Normal depth is left-to-right. Explicit behind relationships override it,
    # even as the moving actor crosses the other during a slide.
    local order
    order=$(_layer_order)
    # One awk for every actor's placement: this used to be six awk spawns per
    # character per frame, and the forks cost more than the arithmetic.
    local placelist="" key
    for name in $order; do
        key=${A_VAR[$name]}
        [[ -n ${INK_L[$key]:-} ]] || _measure "$key"
        placelist+="$name|${A_SCALE[$name]}|${BASE_SCALE[$name]:-1}|${A_POS[$name]}|${A_ALPHA[$name]}|${INK_L[$key]}|${INK_B[$key]}|${FILE_H[$key]}|$(body_centre "$key")|${FILE_W[$key]:-0}"$'\n'
    done
    local i=0
    while IFS='|' read -r name sc_ b_ p_ a_ il_ ib_ fh_ bc_ fw_; do
        [[ -n $name ]] || continue

        # A_POS is the fraction of the screen the character's leftmost *ink*
        # column sits at.  The file carries padding to the left of that, which
        # has to be subtracted -- and the padding scales with the art.
        # She also stands on the floor by the bottom of her ink, not the bottom
        # of the file: the animated scale is what keeps her feet down as she
        # grows.  And the renderer puts sprite row y at LY+y-1, so the last row
        # lands on ROWS only when LY = ROWS - height + 1; without the +1 she
        # stands one row up, which reads as floating.
        # p is where the layout wants this character's canvas left edge.  Poses
        # of the same character do not agree about where her body sits inside
        # the canvas -- Sayori's 3a is three cells left of ori16 -- so the bodies
        # are lined up rather than the canvas edges, and she does not slide when
        # the pose changes.
        read -r x y sc <<< "$(awk -v s="$sc_" -v b="$b_" -v p="$p_" -v c="$COLS" \
            -v l="$il_" -v ib="$ib_" -v fh="$fh_" -v r="$ROWS" \
            -v bc="$bc_" -v fw="$fw_" 'BEGIN{
                sc = s * b
                x = p * c
                if (fw > 0 && bc > 0) x += (fw - 1) / 2 - (bc - 1)
                else x -= int((l - 1) * sc + 0.5)
                x = int(x + 0.5)
                inkb = int((fh - ib) * sc + 0.5)
                fhs = int(fh * sc + 0.5)
                y = r - fhs + inkb + 1
                printf "%d %d %.6f", int(x), y, sc
            }')"
        key=${A_VAR[$name]}
        files+=("$key")
        i=$(( i + 1 ))
        # a hop is a temporary lift of the drawn row, not a change of position
        y=$(( y - ${A_BOB[$name]:-0} ))
        printf 'sp %d %s %s %s %s %s\n' "$i" "$name" "$x" "$y" "$sc" "$a_" >> "$plan"
    done <<< "$placelist"
    # Build the whole frame in a buffer and write it once.  When the layers are
    # written as separate chunks the terminal paints them in that order: the
    # characters land over last frame's box, then the box is repainted over
    # them, and the eye sees it flicker.  One write means one repaint.
    # The background art often sets only a foreground colour. Start from the
    # terminal defaults so the last dialogue frame's fill cannot tint the stage.
    local frame=$'\e[0m'
    # On cutscene exit, wipe the full stage in this same frame so small
    # backgrounds cannot leave parts of the previous cutscene around them.
    if (( BG_CLEAR_NEXT )); then frame+=$(_clear_stage); BG_CLEAR_NEXT=0; fi
    # Cutscene art can be smaller than the terminal. Clear the whole stage so
    # the previous room or frame cannot remain visible around its edges.
    [[ -n $CUTSCENE_NAME ]] && frame+=$(_cutscene_clear_stage)
    if [[ -n $BG || -n ${BG_FROM:-} ]]; then
        # every row opens with its own cursor move, so the row newlines have to
        # go too: a written newline scrolls the screen (see appear.sh)
        if (( BG_LAYER_SET )); then
            frame+=$BG_LAYER
        else
            frame+=$(tr -d "\036\r\n" < "$_plan.bg")
        fi
    else
        # No background: the stage is the terminal's own blank screen, and a
        # frame that paints *only* the characters never erases the last one.
        # Each move a character makes would leave the cells she was drawn in
        # behind her -- a trail of after-images that only stops at the edge of
        # the screen, because nothing ever repaints the rest of the row.
        #
        # So an empty stage is painted too: every row cleared to blank, in the
        # same one-write frame as everything else.
        frame+=$(_clear_stage)
    fi
    # The plate rows are repainted with the stage *before* the cast is drawn, not
    # after.  They are two rows of background that the characters stand in front
    # of, so anything painted there has to go down first and be covered by the
    # sprite: doing it afterwards cuts the doki off at the knees.
    # A fade layer already contains the dimmed stage; restoring cached rows
    # here would paint a bright strip of the fully lit frame over the fade.
    (( BG_LAYER_SET )) || frame+=$(_plate_clear_bg)
    if (( ${#files[@]} )); then
        local slines=""
        slines=$(LC_ALL=C awk -v PLAN="$plan" -v TCOLS="$COLS" -v TROWS="$ROWS" -v NOBG=1 \
            -v HASKEY=1 -v KEYFLOOD=1 -v KEYR=0 -v KEYG=0 -v KEYB=0 \
            -f "$here/lib/render.awk" "$plan" "${files[@]}" | tr -d "\036\r\n")
        frame+=$'\e[0m'$slines
    fi
    frame+=$(_dialogue_frame)   # the box lives over the scene, not in it
    # The strip comes last: it sits on the box's own bottom text row, and the box
    # repaints every row of itself, so anything drawn before it is wiped.
    frame+=$(_buttons_frame)
    frame+=$(_choice_paint)
    printf '%s\033[0m' "$frame"
}

# A blank stage, as a frame: every row cleared, each with its own cursor move.
# Used when a scene has no background at all, so that the characters are not the
# only thing being painted over whatever was on screen before.
_clear_stage() {
    local row out=""
    for (( row = 1; row <= ROWS; row++ )); do
        out+=$'\e'"[${row};1H"$'\e[0m'$'\e[K'
    done
    printf '%s' "$out"
}

# The title intro fades on black. Use that same backdrop for cutscenes even if
# the terminal's default background is another color or the art is smaller.
_cutscene_clear_stage() {
    local row out=""
    for (( row = 1; row <= ROWS; row++ )); do
        out+=$'\e'"[${row};1H"$'\e[0m\e[40m\e[K'
    done
    printf '%s\033[0m' "$out"
}

# Cross-fade the stage into a new background.  The old art is rendered as it is;
# the new one is mixed in as a colour overlay, so cells carry on darkening into
# the new picture instead of one image being swapped for another.  Done in one
# pass here rather than in draw(), because it is a transition, not a state.
_bg_fade() {
    (( FASTFORWARD )) && return 1
    local to=$1 plan=$_plan.fadeplan a layer t0 now half_ms
    [[ -n $BG && $to != "$BG" ]] || return 1

    # A cross-dissolve, done as two halves through black: the old room darkens
    # out, then the new one lights up.  The renderer can dim a background
    # towards black by a factor, which is exactly a fade; it cannot blend two
    # pictures, and an overlap would look like a doubled image anyway.  Going
    # through black is what DDLC does and it is what the terminal can show.
    #
    # Each half runs on a clock rather than a frame count.  A frame is a full
    # re-render, which on a wide terminal costs more than a sleep does, so a
    # fixed number of frames with a fixed sleep turns 0.7s of fade into two
    # seconds of drifting.  Instead the mix is derived from the elapsed time:
    # whatever frames fit in the budget are the frames you get.
    half_ms=$(( BG_FADE_MS / 2 ))

    # ---- the old room, out ----------------------------------------------
    t0=$(now_ms)
    while :; do
        now=$(now_ms); local left=$(( half_ms - (now - t0) ))
        (( left <= 0 )) && break
        a=$(awk -v l="$left" -v n="$half_ms" 'BEGIN{printf "%.4f", l / n}')
        printf 'bg 1 %s %s\n' "$BG" "$a" > "$plan"
        layer=$(LC_ALL=C awk -v PLAN="$plan" -v TCOLS="$COLS" -v TROWS="$ROWS" \
            -f "$here/lib/render.awk" "$plan" "$BG" 2>/dev/null | tr -d "\036\r\n")
        BG_LAYER=$layer; BG_LAYER_SET=1
        draw
    done

    # the moment between: black, and the cache for the old room no longer holds
    BG_LAYER=""; BG_LAYER_SET=1
    draw

    # ---- the new room, in ------------------------------------------------
    # The render of the incoming art is charged to the second half's budget:
    # it is a full pass over the picture, and paying for it on top of the fade
    # is what made the whole thing run long.
    t0=$(now_ms)
    _bg_render_for "$to"
    while :; do
        now=$(now_ms); local left=$(( half_ms - (now - t0) ))
        (( left <= 0 )) && break
        a=$(awk -v l="$left" -v n="$half_ms" 'BEGIN{printf "%.4f", 1 - l / n}')
        printf 'bg 1 %s %s\n' "$to" "$a" > "$plan"
        layer=$(LC_ALL=C awk -v PLAN="$plan" -v TCOLS="$COLS" -v TROWS="$ROWS" \
            -f "$here/lib/render.awk" "$plan" "$to" 2>/dev/null | tr -d "\036\r\n")
        BG_LAYER=$layer; BG_LAYER_SET=1
        draw
    done
    BG_LAYER=""; BG_LAYER_SET=0
    rm -f "$plan"
    return 0
}

# Render a background into the cache without making it the current one.  The
# cache is keyed on $BG, so this borrows it.
_bg_render_for() {
    local keep=$BG
    BG=$1
    _bg_render
    BG=$keep
}

# Fade the stage out where there is nothing to fade *to* -- the next room has no
# art yet.  Same mix as a cross-fade, run to zero: the picture darkens and is
# gone, so a missing background reads as a fade rather than a hole.
_bg_fade_out() {
    (( FASTFORWARD )) && return 0
    local plan=${_plan}.fadeoutplan a layer t0 now left
    [[ -n $BG ]] || return 0
    t0=$(now_ms)
    while :; do
        now=$(now_ms); left=$(( BG_FADE_MS - (now - t0) ))
        (( left <= 0 )) && break
        a=$(awk -v l="$left" -v n="$BG_FADE_MS" 'BEGIN{printf "%.4f", l / n}')
        printf 'bg 1 %s %s\n' "$BG" "$a" > "$plan"
        layer=$(LC_ALL=C awk -v PLAN="$plan" -v TCOLS="$COLS" -v TROWS="$ROWS" \
            -f "$here/lib/render.awk" "$plan" "$BG" 2>/dev/null | tr -d "\036\r\n")
        BG_LAYER=$layer; BG_LAYER_SET=1
        draw
    done
    BG_LAYER=""; BG_LAYER_SET=0
    rm -f "$plan"
}

# Fade the whole stage (background and cast) through black, repaint, fade back.
# Used between scenes, where a cross-fade would read as "she walked into a
# different room" rather than "the scene changed".
_scene_fade() {
    local frames=$FRAMES i t
    (( frames > 0 )) || frames=1
    if (( ! WAIT )) || [[ ! -t 1 ]]; then
        BG_LAYER=""
        return 0
    fi
    for (( i = 1; i <= frames; i++ )); do
        t=$(awk -v i="$i" -v n="$frames" 'BEGIN{printf "%.6f", i / n}')
        # the cast goes with it: this is a blackout, not a background change
        printf '\e[0m\e[48;2;0;0;0m'
        (( i < frames )) && sleep "$(awk -v ms="$SCENE_FADE_MS" -v n="$frames" \
            'BEGIN{printf "%.3f", ms / 1000 / n}')"
    done
}

# ---- timing ----------------------------------------------------------------
# milliseconds, as a plain integer, for a deadline
now_ms() {
    local t
    if [[ -n ${EPOCHREALTIME:-} ]]; then
        t=${EPOCHREALTIME//[.,]/}          # microseconds, as a plain integer
        printf '%s\n' "$(( t / 1000 ))"
    else
        printf '%s\n' "$(( $(date +%s%N) / 1000000 ))"
    fi
}

_now() { if [[ -n ${EPOCHREALTIME:-} ]]; then NOW=${EPOCHREALTIME/./}; else NOW=$(date +%s%6N); fi; }
_sleep_until() {
    local target=$1 left
    while :; do
        _now; left=$((target - NOW))
        ((left <= 0)) && return
        ((left > 1500)) && sleep 0.001
    done
}

# Animate every actor from S_* to T_*, drawing each step.  This is the only
# place that knows about time, so every verb is a matter of setting targets.
tween() {
    local dur=${1:-$MOVE_MS} n frames i t e name a p sc t0 step
    if (( FASTFORWARD )); then
        _tween_land
        # Match the ordinary tween's removal of characters faded off stage;
        # otherwise a later unhide can resurrect a character who already left.
        _tween_prune
        # Replace the replay template, including removals, rather than keeping
        # stale actors from earlier frames.
        local rn
        RS_ALPHA=(); RS_POS=(); RS_SCALE=(); RS_VAR=(); RS_HIDDEN=()
        for rn in "${!A_VAR[@]}"; do
            RS_ALPHA[$rn]=${A_ALPHA[$rn]:-0}
            RS_POS[$rn]=${A_POS[$rn]:-0}
            RS_SCALE[$rn]=${A_SCALE[$rn]:-1}
            RS_VAR[$rn]=${A_VAR[$rn]}
            [[ -n ${HIDDEN[$rn]:-} ]] && RS_HIDDEN[$rn]=1
        done
        return 0
    fi
    frames=$FRAMES
    ((frames > 0)) || frames=1
    t0=$(( dur / frames ))
    ((t0 > 0)) || t0=1
    _now; local start=$NOW
    for ((i = 1; i <= frames; i++)); do
        t=$(awk -v i="$i" -v n="$frames" 'BEGIN{printf "%.6f", i / n}')
        e=$(awk -v t="$t" 'BEGIN{printf "%.6f", 1 - (1 - t) * (1 - t)}')
        for name in "${!A_ALPHA[@]}"; do
            a=$(awk -v a="${S_ALPHA[$name]:-0}" -v b="${T_ALPHA[$name]:-0}" -v e="$e" \
                'BEGIN{printf "%.4f", a + (b - a) * e}')
            p=$(awk -v a="${S_POS[$name]:-0}" -v b="${T_POS[$name]:-0}" -v e="$e" \
                'BEGIN{printf "%.6f", a + (b - a) * e}')
            sc=$(awk -v a="${S_SCALE[$name]:-1}" -v b="${T_SCALE[$name]:-1}" -v e="$e" \
                'BEGIN{printf "%.4f", a + (b - a) * e}')
            A_ALPHA[$name]=$a; A_POS[$name]=$p; A_SCALE[$name]=$sc
        done
        draw
        (( i < frames )) && _sleep_until $((start + i * t0 * 1000 ))
    done
    _tween_land
    _tween_prune
}

# Hidden actors stay available for unhide; actors that actually faded out do
# not. Apply the same rule during live play and fast-forward replay.
_tween_prune() {
    local name
    for name in "${!A_ALPHA[@]}"; do
        if awk -v a="${A_ALPHA[$name]}" 'BEGIN{exit !(a <= 0.001)}' && \
           [[ -z ${HIDDEN[$name]:-} ]]; then
            unset 'A_VAR[$name]' 'A_POS[$name]' 'A_ALPHA[$name]' 'A_SCALE[$name]' \
                  'S_POS[$name]' 'S_ALPHA[$name]' 'S_SCALE[$name]' \
                  'T_POS[$name]' 'T_ALPHA[$name]' 'T_SCALE[$name]'
        fi
    done
}

# snapshot: everything starts where it is now
snapshot() {
    local name
    # In a replay the drawn state *is* the target: nothing animates, and every
    # verb lands immediately (see tween).  Starting a movement from the drawn
    # state would therefore mean starting it from the target, and a snapshot
    # that reset the target to the drawn alpha would undo every fade that had
    # already happened above the loaded line.
    (( FASTFORWARD )) && return 0
    for name in "${!A_ALPHA[@]}"; do
        S_ALPHA[$name]=${A_ALPHA[$name]:-0}
        S_POS[$name]=${A_POS[$name]:-0}
        S_SCALE[$name]=${A_SCALE[$name]:-1}
        T_ALPHA[$name]=${A_ALPHA[$name]:-0}
        T_POS[$name]=${A_POS[$name]:-0}
        T_SCALE[$name]=${A_SCALE[$name]:-1}
    done
}

# Land every actor exactly on its target, with no frames in between.  This is
# the animation's landing step, and during a replay it is the *whole*
# animation: a character who is fading out is drawn at alpha 0 until the fade
# runs, and a replay that skipped this would leave everyone who ever faded in
# stuck at the alpha they were cast with.
_tween_land() {
    local name
    for name in "${!A_ALPHA[@]}"; do
        A_ALPHA[$name]=${T_ALPHA[$name]:-0}
        A_POS[$name]=${T_POS[$name]:-0}
        A_SCALE[$name]=${T_SCALE[$name]:-1}
    done
}

on_screen() { [[ -n ${A_VAR[$1]:-} && ${T_ALPHA[$1]:-0} != 0 ]]; }

# ---- added / removed choreography -----------------------------------------
# Positions for a cast come from the count, which is what DDLC does: a lone
# character stands centre, a pair stands left and right, three fill L/C/R.
layout_for() {   # layout_for N i -> position of the i-th of N
    local n=$1 i=$2
    case $n in
        1) printf '0.50\n' ;;
        2) if ((i == 0)); then printf '0.25\n'; else printf '0.75\n'; fi ;;
        3) case $i in 0) printf '0.18\n' ;; 1) printf '0.50\n' ;; *) printf '0.82\n' ;; esac ;;
        4) case $i in 0) printf '0.10\n' ;; 1) printf '0.37\n' ;; 2) printf '0.63\n' ;; *) printf '0.90\n' ;; esac ;;
        *) awk -v i="$i" -v n="$n" 'BEGIN{printf "%.4f\n", 0.06 + 0.88 * i / (n - 1)}' ;;
    esac
}

# ---- verbs -----------------------------------------------------------------
v_bg() {
    [[ -n ${1:-} ]] || die "bg wants a name"
    # While a cutscene is displayed, stage the next room behind it; the
    # visible frame stays in place until `cutscene end` reveals that room.
    if [[ -n $CUTSCENE_NAME ]]; then
        if [[ $1 == none ]]; then CUTSCENE_RETURN_BG=""; return 0; fi
        if ddlc_resolve_bg "$1"; then
            CUTSCENE_RETURN_BG=$REPLY
        else
            warn "no such background: $1 -- keeping the cutscene's return background"
        fi
        return 0
    fi
    if [[ $1 == none ]]; then BG=""; return 0; fi
    if ! ddlc_resolve_bg "$1"; then
        # Missing art should not end the scene: a script is written before every
        # last file exists.  Say so once and carry on with a blank stage.
        warn "no such background: $1 (have: $(ddlc_backgrounds | tr '\n' ' ')or none) -- drawing it empty"
        # still fade the old art out: the script asked for a change of place,
        # and an empty stage arriving with a snap reads as a bug
        if [[ -n $BG ]] && (( WAIT )) && [[ -t 1 ]]; then
            _bg_fade_out
        fi
        BG=""
        draw
        return 0
    fi
    local to=$REPLY
    # A background change cross-fades when there is something to fade from and
    # the screen can be animated.  With --no-wait (or no tty) it is just a swap:
    # nothing is watching, and a fade there only costs time.
    if [[ -n $BG && $to != "$BG" ]] && (( WAIT )) && [[ -t 1 ]]; then
        _bg_fade "$to" && BG=$to
        [[ $BG == "$to" ]] || BG=$to
        BG_FROM=""
        draw
        return 0
    fi
    BG=$to
    draw
}

# Blend the current cutscene with a destination image without going through
# black. A missing destination means the original stage had no background.
# Save replay and capture mode reconstruct state without playing the animation.
_cutscene_crossfade() {
    local from=$1 to=${2:-} blend_ms=$3 plan layer start elapsed remaining level thousandths
    (( WAIT && ! FASTFORWARD )) && [[ -t 1 ]] || return 0
    plan=${_plan}.cutsceneplan
    : > "$plan"
    if [[ -z $to ]]; then to=${_plan}.cutsceneblank; : > "$to"; fi
    start=$(now_ms)
    while :; do
        elapsed=$(( $(now_ms) - start ))
        (( elapsed >= blend_ms )) && break
        thousandths=$(( elapsed * 1000 / blend_ms ))
        (( thousandths < 250 )) && thousandths=250
        printf -v level '0.%03d' "$thousandths"
        layer=$(LC_ALL=C awk -v PLAN="$plan" -v TCOLS="$COLS" -v TROWS="$ROWS" \
            -v CUTSCENE_BLEND="$level" -f "$here/lib/render.awk" "$plan" "$from" "$to" | tr -d "\036\r\n")
        BG_LAYER=$layer BG_LAYER_SET=1
        draw
        remaining=$(( blend_ms - ($(now_ms) - start) ))
        if (( remaining > 0 )); then
            (( remaining > 40 )) && remaining=40
            sleep "0.$(printf '%03d' "$remaining")"
        fi
    done
    BG_LAYER="" BG_LAYER_SET=0
    rm -f "$plan" "${_plan}.cutsceneblank"
}

# A cutscene is a numbered full-stage image sequence; text and character
# directives continue to use the ordinary stage and dialogue renderer.
v_cutscene() {
    local arg=${1:-} file next level plan layer
    [[ -n $arg ]] || { warn 'cutscene: expected a name, progress, or end'; return 0; }
    if [[ $arg == end ]]; then
        [[ -n $CUTSCENE_NAME ]] || { warn 'cutscene end: no active cutscene'; return 0; }
        clear_cast
        file=$CUTSCENE_RETURN_BG
        if [[ -n $file && ! -r $file ]]; then
            warn "cutscene end: background '$file' is missing -- fading to an empty stage"
            file=""
        fi
        _cutscene_crossfade "$BG" "$file" "$BG_FADE_MS"
        BG=$file CUTSCENE_NAME="" CUTSCENE_FRAME=0 CUTSCENE_RETURN_BG="" BG_CLEAR_NEXT=1
        draw
        return 0
    fi
    if [[ $arg == progress ]]; then
        [[ -n $CUTSCENE_NAME ]] || { warn 'cutscene progress: no active cutscene'; return 0; }
        next=$((CUTSCENE_FRAME + 1))
        file=$DDLC_ROOT/cutscenes/$CUTSCENE_NAME/$next.ans
        [[ -r $file ]] || { warn "cutscene: missing frame $CUTSCENE_NAME/$next.ans -- keeping the current frame"; return 0; }
        _cutscene_crossfade "$BG" "$file" 250
        CUTSCENE_FRAME=$next
        BG=$file
        draw
        return 0
    fi
    [[ $arg =~ ^[a-zA-Z0-9_-]+$ ]] || { warn "cutscene: invalid name '$arg'"; return 0; }
    clear_cast
    file=$DDLC_ROOT/cutscenes/$arg/1.ans
    if [[ ! -r $file ]]; then
        warn "cutscene: missing frame $arg/1.ans -- keeping the current background"
        return 0
    fi
    # Starting another cutscene while one is already active retains the room
    # underneath rather than treating the old cutscene as a background.
    [[ -n $CUTSCENE_NAME ]] || CUTSCENE_RETURN_BG=$BG
    CUTSCENE_NAME=$arg CUTSCENE_FRAME=1 BG=$file
    # Same fade-in levels and cadence as the title intro. The frame remains a
    # normal background afterwards, including during saves, dialogue and casts.
    if (( WAIT && ! FASTFORWARD )) && [[ -t 1 ]]; then
        plan=${_plan}.cutsceneplan
        for level in 0.25 0.45 0.65 0.82 1; do
            # Exactly the same sprite renderer, alpha and no-key settings as
            # _paint_art in title.sh (not the room/background fade renderer).
            printf 'sp 1 title 1 1 1 %s\n' "$level" > "$plan"
            layer=$(LC_ALL=C awk -v PLAN="$plan" -v TCOLS="$COLS" -v TROWS="$ROWS" \
                -v HASKEY=0 -v KEYFLOOD=0 -f "$here/lib/render.awk" "$plan" "$BG" | tr -d "\036\r\n")
            BG_LAYER=$layer BG_LAYER_SET=1
            draw
            sleep 0.04
        done
        BG_LAYER="" BG_LAYER_SET=0
        rm -f "$plan"
    fi
    draw
}

v_cast() {
    # An explicit new layout supersedes temporary intrusion offsets.
    INTRUDE_DELTA=()
    # A new cast layout ends any previous intentional overlap.
    BEHIND=()
    local name i=0 n=${#@} pos
    (( n )) || { clear_cast; return 0; }
    # `cast none` reads naturally in a script; it means the stage empties
    if (( n == 1 )) && [[ ${1,,} == none ]]; then clear_cast; return 0; fi
    # Resolve every name first, so a typo does not half-change the scene.  A
    # character with no art yet is skipped with a warning rather than killing
    # the run -- scenes get written before the art is drawn.
    local -A var=()
    local -a keep=()
    for name in "$@"; do
        if ! ddlc_resolve_sprite "$name"; then
            (( $? == 2 )) && die "'$name' is ambiguous: $(printf '%s ' $REPLY)"
            warn "no such sprite: $name -- leaving her out"
            continue
        fi
        var[$name]=$REPLY
        keep+=("$name")
    done
    [[ ${#keep[@]} -gt 0 ]] || { clear_cast; return 0; }
    set -- "${keep[@]}"
    n=${#@}
    # how wide is everybody?  the layout needs the real widths, because these
    # sprites are large enough that "four even slots" often does not fit
    local -a widths=()
    for name in "$@"; do widths+=("$(sprite_width "${var[$name]}" "${var[$name]}")"); done
    local -a xs
    read -ra xs <<< "$(ddlc_pack "${widths[@]}")"

    snapshot
    i=0
    local pending=0
    for name in "$@"; do
        pos=${xs[i]}
        T_POS[$name]=$pos
        T_ALPHA[$name]=1
        # she arrives at her idle size; show_line takes her to 1 if she speaks
        T_SCALE[$name]=$SPEAK_IDLE
        if ! on_screen "$name"; then
            S_ALPHA[$name]=0
            S_POS[$name]=$pos
            S_SCALE[$name]=0.94
            A_ALPHA[$name]=0
            A_POS[$name]=$pos
            A_SCALE[$name]=0.94
        fi
        # `cast` is a re-layout, not a reset.  Someone already on stage keeps
        # the art she is in -- otherwise `cast monika natsuki yuri` would put
        # Natsuki back in her default pose and undo the `natsuki pose y14`
        # above it, with no `pose` line able to win, because the next `cast`
        # would overwrite it again.
        if [[ -n ${A_VAR[$name]:-} && ( ${T_ALPHA[$name]:-0} != 0 || -n ${HIDDEN[$name]:-} ) ]]; then
            var[$name]=${A_VAR[$name]}
        fi
        # a pose set while she was off stage wins over the default
        [[ -n ${PENDING_POSE[$name]:-} ]] && var[$name]=${PENDING_POSE[$name]}
        unset 'PENDING_POSE[$name]'
        A_VAR[$name]=${var[$name]}
        # A hidden character is laid out but stays invisible: `hide` is how a
        # scene says "she is here but not on screen", and a later `cast` must
        # not undo it.  `unhide` is the way back.
        if [[ -n ${HIDDEN[$name]:-} ]]; then
            T_ALPHA[$name]=0; A_ALPHA[$name]=0; S_ALPHA[$name]=0
        else
            unset 'HIDDEN[$name]'
        fi
        i=$((i + 1))
    done
    # anyone not in the new cast leaves
    for name in "${!A_VAR[@]}"; do
        if ! [[ " $* " == *" $name "* ]]; then
            T_ALPHA[$name]=0
            T_POS[$name]=${A_POS[$name]}
            T_SCALE[$name]=${A_SCALE[$name]}
        fi
    done
    tween "$APPEAR_MS"
}


clear_cast() {
    BEHIND=()
    INTRUDE_DELTA=()
    local name
    snapshot
    for name in "${!A_VAR[@]}"; do
        T_ALPHA[$name]=0
        T_POS[$name]=${A_POS[$name]}
        T_SCALE[$name]=${A_SCALE[$name]}
    done
    tween "$APPEAR_MS"
}

v_place() {
    local name=${1:-} pos=${2:-}
    [[ -n $name ]] || die "place wants a character"
    on_screen "$name" || die "place: '$name' is not on screen (use cast first)"
    [[ -n $pos ]] || die "place wants a position"
    local w
    w=$(sprite_width "${A_VAR[$name]}" "${A_VAR[$name]}")
    if [[ $pos =~ ^[1-4]$ ]]; then
        pos=${_DDLC_SLOT[$((pos - 1))]}
    elif [[ $pos =~ ^-?[0-9.]+$ ]]; then
        :   # a raw fraction: taken literally
    else
        ddlc_named_position "$pos" "$w" "$COLS" || die "place: unknown position '$pos'"
        pos=$REPLY
    fi
    snapshot
    T_POS[$name]=$pos
    T_ALPHA[$name]=1
    tween "$MOVE_MS"
}

v_move() { v_place "$@"; }

v_appear() {
    local name=${1:-} pos=${2:-}
    [[ -n $name ]] || die "appear wants a character"
    ddlc_resolve_sprite "$name" || die "no such sprite: $name"
    snapshot
    [[ -n $pos ]] && { T_POS[$name]=$(ddlc_named_position "$pos" 2>/dev/null || printf '%s\n' "$pos"); }
    T_ALPHA[$name]=1
    T_SCALE[$name]=$SPEAK_IDLE
    S_ALPHA[$name]=0; S_SCALE[$name]=0.94
    if [[ -z ${A_POS[$name]:-} ]]; then
        A_POS[$name]=${T_POS[$name]:-0.5}
        S_POS[$name]=${A_POS[$name]}
        T_POS[$name]=${A_POS[$name]}
    fi
    A_VAR[$name]=$REPLY
    A_ALPHA[$name]=0
    A_SCALE[$name]=0.94
    tween "$APPEAR_MS"
}

v_leave() {
    local name=${1:-}
    [[ -n $name ]] || die "leave wants a character"
    on_screen "$name" || return 0
    snapshot
    T_ALPHA[$name]=0
    T_POS[$name]=${A_POS[$name]}
    T_SCALE[$name]=${A_SCALE[$name]}
    tween "$APPEAR_MS"
}

# enter/exit/intrude: park off the edge, then slide in.  The offscreen position
# is one sprite width past the edge, so she is fully out of frame.
# Where to park a character so she is completely off screen.  The renderer
# places her by her left cell, and a position is the fraction of the screen her
# *centre* sits at, so "just off the left edge" is
#     centre = -(w/2 + 1) / COLS
# measured in cells against the sprite's real (scaled) width.  Anything further
# out only makes the slide longer.
_edge_pos() {   # _edge_pos SIDE CHAR -> fraction that puts her fully off screen
    local side=$1 name=$2 w
    w=$(sprite_width "${A_VAR[$name]}" "${A_VAR[$name]}")
    awk -v s="$side" -v w="$w" -v c="$COLS" 'BEGIN{
        c = (c > 0) ? c : 80
        if (s == "left") printf "%.6f\n", -(w + 2) / c
        else             printf "%.6f\n", 1 + 2 / c
    }'
}

# ---- collision --------------------------------------------------------------
# Two characters overlap when their drawn columns do.  These are the cells the
# renderer will actually paint, so "fits" means "does not overlap anyone else".
_sprite_cells() {   # _sprite_cells CHAR -> "first last" columns of her ink
    local name=$1 key w x pos=${A_POS[$1]}
    key=${A_VAR[$name]}
    w=$(sprite_width "$key" "$key")
    # During an intrusion, other actors are already moving to their targets.
    # Find the landing position against those targets, not their old positions.
    [[ ${_SETTLE_TARGET:-0} == 1 ]] && pos=${T_POS[$name]:-$pos}
    x=$(awk -v p="$pos" -v c="$COLS" 'BEGIN{ printf "%d", p * c + 1 }')
    printf '%s %s\n' "$x" $((x + w - 1))
}

_cols_of() {   # _cols_of POS WIDTH -> "first last"
    awk -v p="$1" -v w="$2" -v c="$COLS" 'BEGIN{
        x0 = int(p * c + 1); printf "%d %d\n", x0, x0 + w - 1 }'
}

_rects_overlap() {   # _rects_overlap a0 a1 b0 b1
    local a0=$1 a1=$2 b0=$3 b1=$4
    (( a0 <= b1 && b0 <= a1 ))
}

# Does a character of width WIDTH_at POS fit without touching anyone else and
# without running off the screen?
_fits_at() {   # _fits_at SKIP_NAME POS WIDTH
    local skip=$1 pos=$2 w=$3 name x0 x1 o0 o1
    read -r x0 x1 <<< "$(_cols_of "$pos" "$w")"
    (( x0 >= 1 && x1 <= COLS - 1 )) || return 1
    for name in "${!A_VAR[@]}"; do
        [[ $name == "$skip" || -n ${HIDDEN[$name]:-} ]] && continue
        [[ ${A_ALPHA[$name]:-0} == 0 ]] && continue
        read -r o0 o1 <<< "$(_sprite_cells "$name")"
        _rects_overlap "$x0" "$x1" "$o0" "$o1" && return 1
    done
    return 0
}

# Sort visible actors left-to-right, then honor explicit depth constraints.
_layer_order() {
    local name target candidate blocker found
    local -a remaining=() ordered=() next=()
    while IFS= read -r name; do [[ -n $name ]] && remaining+=("$name"); done < <(
        for name in "${!A_ALPHA[@]}"; do
            [[ ${A_ALPHA[$name]%%%.*} != 0 || ${A_ALPHA[$name]} != 0 ]] || continue
            printf '%s %s\n' "${A_POS[$name]}" "$name"
        done | sort -n | awk '{print $2}'
    )
    while (( ${#remaining[@]} )); do
        candidate=""
        for name in "${remaining[@]}"; do
            found=0
            for blocker in "${remaining[@]}"; do
                [[ ${BEHIND[$blocker]:-} == "$name" ]] && { found=1; break; }
            done
            (( found )) || { candidate=$name; break; }
        done
        # Defensive fallback if malformed state ever creates a cycle.
        [[ -n $candidate ]] || candidate=${remaining[0]}
        ordered+=("$candidate"); next=()
        for name in "${remaining[@]}"; do [[ $name != "$candidate" ]] && next+=("$name"); done
        remaining=("${next[@]}")
    done
    printf '%s\n' "${ordered[@]}"
}

# ---- packing ---------------------------------------------------------------
# Positions are literal, so laying characters out means solving "where do these
# W1..Wn widths go" -- with art this wide the slots do not always fit.  Pack
# left to right and report where each one ends up; when they cannot all fit,
# they will overlap, and that is the scene's problem rather than something to
# silently paper over.
ddlc_pack() {   # ddlc_pack W1 W2 ... -> "x1 x2 ..." (fractions, left edges)
    local -a want=("$@") pos=() c=$COLS gap=8 total=0 i n=${#want[@]}
    for i in "${want[@]}"; do total=$((total + i)); done
    total=$((total + gap * (n - 1)))
    local spare=$(( (c - 1) - total ))
    if (( n > 1 && spare < 0 )); then
        local span=$(( (c - 1) - want[n - 1] ))
        (( span < 0 )) && span=0
        for ((i = 0; i < n; i++)); do
            pos+=("$(awk -v i="$i" -v n="$n" -v sp="$span" -v c="$c" 'BEGIN{ printf "%.6f", (sp * i / (n - 1)) / c }')")
        done
    else
        (( spare < 0 )) && spare=0
        local cur=$(( spare / 2 ))
        for ((i = 0; i < n; i++)); do
            pos+=("$(awk -v x="$cur" -v c="$c" 'BEGIN{ printf "%.6f", x / c }')")
            cur=$(( cur + want[i] + gap ))
        done
    fi
    printf '%s\n' "${pos[*]}"
}

# ---- where does a character stop when she slides in? ------------------------
# Nearest spot to POS (packed against the side she came from) that shows her
# whole body and overlaps nobody.  Steps in single cells so a tight screen
# still finds the tightest gap that works.
_settle_pos() {   # _settle_pos CHAR POS FROM_SIDE WIDTH -> fraction
    local skip=$1 pos=$2 side=$3 w=$4 c=$COLS
    local dir i d p x0 x1 best bestcost cost name o0 o1
    [[ $side == left ]] && dir=-1 || dir=1

    # 1. nearest spot, in single cells, that shows her whole body and does not
    #    touch anybody.  Scanned starting towards the side she came from, so she
    #    stops as near that edge as she can instead of drifting to the middle.
    for (( i = 0; i <= c; i++ )); do
        for d in "$dir" "$(( -dir ))"; do
            p=$(awk -v p="$pos" -v i="$i" -v d="$d" -v c="$c" 'BEGIN{ printf "%.6f", p + d * i / c }')
            if _fits_at "$skip" "$p" "$w"; then printf '%s\n' "$p"; return 0; fi
        done
    done

    # 2. The screen is too full for her.  Overlapping a little beats overlapping
    #    a lot, so take the spot that covers the fewest existing cells, breaking
    #    ties towards the edge she came from.
    best=$pos; bestcost=-1
    for (( i = 0; i <= c; i++ )); do
        p=$(awk -v p="$pos" -v i="$i" -v d="$dir" -v c="$c" 'BEGIN{ printf "%.6f", p + d * i / c }')
        read -r x0 x1 <<< "$(_cols_of "$p" "$w")"
        cost=0
        for name in "${!A_VAR[@]}"; do
            [[ $name == "$skip" || -n ${HIDDEN[$name]:-} ]] && continue
            [[ ${A_ALPHA[$name]:-0} == 0 ]] && continue
            read -r o0 o1 <<< "$(_sprite_cells "$name")"
            # cells of overlap
            cost=$(( cost + (x1 < o1 ? x1 : o1) - (x0 > o0 ? x0 : o0) + 1 ))
        done
        # a spot that hangs off the screen is worse than one that does not
        (( x0 < 1 || x1 >= c )) && cost=$(( cost + 1000 ))
        if (( bestcost < 0 || cost < bestcost )); then best=$p; bestcost=$cost; fi
    done
    printf '%s\n' "$best"
}

# Shift the visible cast four cells away from the incoming side, clamping at
# the stage edge. Store each actual offset so nested intrusions can unwind
# independently without undoing unrelated movements.
_intrude_make_room() {
    local intruder=$1 side=$2 actor width dest delta key
    for actor in "${!A_VAR[@]}"; do
        [[ $actor == "$intruder" || -n ${HIDDEN[$actor]:-} ]] && continue
        on_screen "$actor" || continue
        width=$(sprite_width "${A_VAR[$actor]}" "${A_VAR[$actor]}")
        read -r dest delta <<< "$(awk -v p="${A_POS[$actor]}" -v c="$COLS" -v w="$width" -v s="$side" 'BEGIN {
            x=p*c; y=x
            if (s == "left") { limit=c-1-w; if (limit>x) { y=x+4; if (y>limit) y=limit } }
            else if (x>0) { y=x-4; if (y<0) y=0 }
            printf "%.8f %.8f", y/c, (y-x)/c
        }')"
        key="$intruder|$actor"
        INTRUDE_DELTA[$key]=$delta
        T_POS[$actor]=$dest
    done
}

# Restore only the offset caused by this intruder. An explicit cast reset
# discards these records, so a later exit cannot undo a new staging layout.
_intrude_restore() {
    local intruder=$1 key actor delta
    for key in "${!INTRUDE_DELTA[@]}"; do
        [[ $key == "$intruder|"* ]] || continue
        actor=${key#*|}; delta=${INTRUDE_DELTA[$key]}
        if [[ -n ${A_VAR[$actor]:-} && -n ${A_POS[$actor]:-} ]]; then
            T_POS[$actor]=$(awk -v p="${A_POS[$actor]}" -v d="$delta" 'BEGIN{printf "%.8f", p-d}')
        fi
        unset 'INTRUDE_DELTA[$key]'
    done
}

# enter: slide in from an edge to a spot that fits, remembering where she
# stopped. Only intrude asks the existing cast to make room.
v_enter() {
    local name=${1:-} side=${2:-left} pos w settle
    [[ -n $name ]] || die "enter wants a character"
    # A pose queued for a character who is not on screen yet -- written as
    # `sayori pose ori1` before `intrude sayori`, which is how a scene says
    # "bring her on in this pose" -- is applied here, before she is drawn.
    # Otherwise she walks on in whatever pose `cast`/`enter` defaults to and
    # only changes once she is already up, which is the visible hitch.
    if [[ -n ${PENDING_POSE[$name]:-} ]]; then
        local want=${PENDING_POSE[$name]}
        ddlc_resolve_sprite "$want" && { A_VAR[$name]=$REPLY; unset 'PENDING_POSE[$name]'; }
    fi
    local _have=${A_VAR[$name]:-}
    if [[ -z $_have ]]; then
        ddlc_resolve_sprite "$name" || die "no such sprite: $name"
        _have=$REPLY
    fi
    if on_screen "$name" && [[ -z ${HIDDEN[$name]:-} ]]; then
        die "enter: '$name' is already on screen (use move, or leave first)"
    fi
    # An intruder can be a previously hidden character. She is visible again
    # after entering and must be able to slide back out on stopintrude.
    unset 'HIDDEN[$name]' 'RS_HIDDEN[$name]'
    snapshot
    if [[ ${INTRUDE_MODE:-0} == 1 ]]; then _intrude_make_room "$name" "$side"; fi
    A_VAR[$name]=$_have
    pos=${POS_HINT:-$(awk -v c="$COLS" 'BEGIN{printf "%.4f", 0.5}')}
    w=$(sprite_width "$_have" "$_have")
    # she starts off screen; where she stops depends on who is already there
    A_POS[$name]=$(_edge_pos "$side" "$name")
    A_ALPHA[$name]=1; A_SCALE[$name]=$SPEAK_IDLE
    S_ALPHA[$name]=1; S_SCALE[$name]=$SPEAK_IDLE
    S_POS[$name]=${A_POS[$name]}
    local _SETTLE_TARGET=${INTRUDE_MODE:-0}
    settle=$(_settle_pos "$name" "$pos" "$side" "$w")
    T_POS[$name]=$settle
    T_ALPHA[$name]=1; T_SCALE[$name]=$SPEAK_IDLE
    ENTER_SIDE[$name]=$side
    ENTER_POS[$name]=$settle
    tween "$MOVE_MS"
}

# exit: slide out to an edge.  Defaults to the side she entered from, so a
# character leaves the way she came unless the scene says otherwise.
v_exit() {
    local name=${1:-} side=${2:-}
    on_screen "$name" || return 0
    [[ -n $side ]] || side=${ENTER_SIDE[$name]:-right}
    snapshot
    _intrude_restore "$name"
    T_POS[$name]=$(_edge_pos "$side" "$name")
    T_ALPHA[$name]=${A_ALPHA[$name]}
    T_SCALE[$name]=${A_SCALE[$name]}
    tween "$MOVE_MS"
    unset 'A_VAR[$name]' 'A_POS[$name]' 'A_ALPHA[$name]' 'A_SCALE[$name]' \
          'S_POS[$name]' 'S_ALPHA[$name]' 'S_SCALE[$name]' \
          'T_POS[$name]' 'T_ALPHA[$name]' 'T_SCALE[$name]' \
          'RS_VAR[$name]' 'RS_POS[$name]' 'RS_ALPHA[$name]' 'RS_SCALE[$name]' 'RS_HIDDEN[$name]' \
          'ENTER_SIDE[$name]' 'ENTER_POS[$name]'
}

# intrude: slide in and stay until stopintrude. Left-side intrusions aim a
# little inside the stage instead of pressing against the edge; the usual
# collision and screen-fit rules still choose the nearest available position.
v_intrude() {
    local name=${1:-} side=${2:-left}
    [[ -n $name ]] || die "intrude wants a character"
    local hint=${POS_HINT:-}
    if [[ -z $hint ]]; then
        if [[ $side == left ]]; then hint=0.08; else hint=1.0; fi
    fi
    # `stopintrude` sends her back out; she stays put until the script says so.
    POS_HINT=$hint INTRUDE_MODE=1 v_enter "$name" "$side"
}

# stopintrude: she is on screen from an earlier `enter` and now leaves.  Use
# this instead of `intrude` when she has dialogue while she is there.
v_stopintrude() {
    local name=${1:-} side=${2:-}
    if on_screen "$name" && [[ -z ${HIDDEN[$name]:-} ]]; then
        v_exit "$name" "$side"
    else
        # An intruder may already have been hidden before stopintrude. The
        # remaining cast still needs to return even though she cannot slide out.
        snapshot
        _intrude_restore "$name"
        tween "$MOVE_MS"
    fi
}

# Slide one character slightly left of another and render her behind the target.
# Deliberate overlap is the point, so do not use collision avoidance here.
v_behind() {
    local who=${1,,} target=${2,,} cursor width destination
    [[ -n $who && -n $target ]] || die "behind wants two characters"
    who=$(ddlc_character_of "$who" 2>/dev/null || printf '%s' "$who")
    target=$(ddlc_character_of "$target" 2>/dev/null || printf '%s' "$target")
    if [[ $who == "$target" ]] || ! on_screen "$who" || ! on_screen "$target"; then
        (( FASTFORWARD )) || warn "behind: both characters must be visible and different ($who, $target)"
        return 0
    fi
    cursor=$target
    while [[ -n $cursor ]]; do
        if [[ $cursor == "$who" ]]; then warn "behind: cyclic depth order"; return 0; fi
        cursor=${BEHIND[$cursor]:-}
    done
    width=$(sprite_width "${A_VAR[$who]}" "${A_VAR[$who]}")
    destination=$(awk -v p="${A_POS[$target]}" -v c="$COLS" -v w="$width" 'BEGIN {
        x = p * c - 2; if (x < 0) x = 0
        if (w < c && x + w > c - 1) x = c - 1 - w
        if (x < 0) x = 0
        printf "%.6f", x / c
    }')
    snapshot
    BEHIND[$who]=$target
    T_POS[$who]=$destination
    tween "$MOVE_MS"
}

# <mc> stands for whatever the player typed at the title screen.  It is written
# with angle brackets because that is how it reads in a script, and expanded
# here rather than in every scene file that wants to use the name.
_expand_names() {
    local t=${1-}
    t=${t//<mc>/$PLAYER_NAME}
    t=${t//<MC>/$PLAYER_NAME}
    printf '%s' "$t"
}

v_say() {
    local rest=$*
    local who=${rest%%:*} text=${rest#*:}
    text=${text# }
    text=$(_expand_names "$text")
    SAY_POSE=${SAY_POSE_NEXT:-}
    SAY_HIDE=${SAY_HIDE_NEXT:-}
    SAY_HIDE_NEXT=""
    MOTION=${MOTION_NEXT:-}
    MOTION_NEXT=""
    SAY_POSE_NEXT=""
    show_line "$who" "$text"
    SAY_POSE=""
    SAY_HIDE=""
    MOTION=""
# `pose X jumps: ...` -- a one-shot hop, played before the line is typed
MOTION="" MOTION_NEXT=""
}

v_text() { D_SLANT=0; show_line "" "$(_expand_names "$*")"; }

v_slanted() {
    local sub=${1:-}
    if [[ $sub == text ]]; then shift; fi
    D_SLANT=1
    show_line "" "$(_expand_names "$*")"
    D_SLANT=0
}

# ---- keyboard --------------------------------------------------------------
# Waiting for a key means putting the terminal in raw mode.  Note the reading is
# always from /dev/tty, never stdin: the scen* loop has stdin redirected to the
# scene file, so `read` without a redirect would eat the script's own lines.
# Piped output has no terminal to read from, so waiting is skipped -- which is
# also what makes the renderer testable.
_tty_raw() {
    [[ -r /dev/tty ]] || return 1
    STTY_SAVED=$(stty -g < /dev/tty 2>/dev/null) || { STTY_SAVED=""; return 1; }
    stty -echo -icanon min 1 time 0 < /dev/tty 2>/dev/null || { _tty_restore; return 1; }
    return 0
}
_tty_restore() {
    [[ -n ${STTY_SAVED:-} ]] || return 0
    stty "$STTY_SAVED" < /dev/tty 2>/dev/null || true
    STTY_SAVED=""
}

# _wait_key -- block until space or enter.  Any other key is ignored, so a
# stray keystroke cannot skip a line; escape or q leaves the scene.
# ---- reading an arrow key ---------------------------------------------------
# An arrow is not one keypress: it is ESC, then '[' and a letter, and on some
# terminals ESC, 'O' and a letter (SS3 -- what a terminal in "application cursor
# keys" mode sends, and what a lot of terminals send for arrows on the first and
# last row of the screen).  A key reader that only knows the CSI form reads the
# bare ESC as "the player wants to leave" and exits the game.
#
# read_arrow -> REPLY is up, down, right, left, or empty when the bytes were not
# an arrow at all.  Nothing here decides that a key means quit: that is the
# caller's business, and a reader that quits on its own is how an arrow key
# closed the program.
read_arrow() {
    REPLY=""
    local k2 k3
    # No second byte within this window means a bare ESC, not an arrow.  Short,
    # because a person pressing ESC wants out and should not feel a lag.
    read -r -s -n1 -t 0.05 k2 < /dev/tty || return 1
    case $k2 in
        '['|O) : ;;
        *) return 1 ;;                 # ESC and something else: not an arrow
    esac
    read -r -s -n1 -t 0.05 k3 < /dev/tty || return 1
    case $k3 in
        A) REPLY=up ;;
        B) REPLY=down ;;
        C) REPLY=right ;;
        D) REPLY=left ;;
        *) return 1 ;;                 # ESC [ 2 ~ and friends: not an arrow
    esac
    return 0
}

_wait_key() {
    (( WAIT )) || return 0
    # a replay is not a read-through: it does not wait for keys
    (( FASTFORWARD )) && return 0
    _tty_raw || return 0
    local k k2 k3 save=$STTY_SAVED
    # A key pressed to finish the typing is consumed there, not here: the reader
    # already saw it, so it must not also count as "advance".  q/escape is the
    # exception -- that still means leave.
    if [[ -n ${TYPE_KEY:-} ]]; then
        k=$TYPE_KEY
        TYPE_KEY=""
        case $k in
            q|Q|$'\e') _tty_restore; exit 0 ;;
        esac
    fi
    while :; do
        if ! IFS= read -r -s -n1 k < /dev/tty; then break; fi
        # `read -n1` hands back an EMPTY string when the key is Enter (the
        # newline is the terminator), so "" means "advance", not "quit".
        case $k in
            ''|' '|$'\n'|$'\r') break ;;
            q|Q) _tty_restore; exit 0 ;;
            s|S) _prompt_save ; continue ;;
            l|L) _handle_load ; continue ;;
            # Any arrow opens the button strip.  Down is the one that reads as
            # "go to the controls below the text", but a player who presses
            # right, or up, or left is reaching for the buttons too, and the
            # strip is where those keys do their work.  Only a key that is not
            # an arrow at all gets as far as the escape case below.
            $'\e')
                if read_arrow; then
                    case $REPLY in
                        down|right) BUTTON_SEL=0 ;;
                        left)       BUTTON_SEL=2 ;;
                        up)         BUTTON_SEL=0 ;;
                    esac
                    music_sfx select1
                    _button_menu
                    _repaint_frame
                    continue
                fi
                # a bare escape is still "leave", as it always was
                _tty_restore; exit 0 ;;
            *) : ;;   # anything else: keep waiting
        esac
    done
    STTY_SAVED=$save
    _tty_restore
    return 0          # must not leak a status: the caller runs under set -e
}

# ---- restoring the stage for a load ----------------------------------------
# A load does not take the clock's word for anything: it reads what the stage
# was and sets it.  Replaying the script to the saved line and trusting the
# animations to land is fragile in a way that is invisible until it is wrong --
# a fade whose frames were skipped, a pose applied to a character who was not
# on screen yet -- so for a load the verbs build a *template* instead: where
# each character stands, how big she is, whether she is drawn, what art she
# has.  The frame that shows the loaded line is drawn from that.
#
# The replay still runs, because it is what computes each of those things, but
# it is only allowed to fill the template in, not to animate.
declare -A RS_ALPHA=() RS_POS=() RS_SCALE=() RS_VAR=() RS_HIDDEN=() POSE_TEMPLATE=()

_rs_reset() {
    RS_ALPHA=(); RS_POS=(); RS_SCALE=(); RS_VAR=(); RS_HIDDEN=(); POSE_TEMPLATE=()
}

# Paint the template onto the live stage and draw it.  Called once, on the line
# that was loaded, just before it is shown.
_rs_apply() {
    local name
    A_VAR=(); A_ALPHA=(); A_POS=(); A_SCALE=(); HIDDEN=()
    S_ALPHA=(); S_POS=(); S_SCALE=(); T_ALPHA=(); T_POS=(); T_SCALE=()
    for name in "${!RS_VAR[@]}"; do
        A_VAR[$name]=${RS_VAR[$name]}
        A_ALPHA[$name]=${RS_ALPHA[$name]:-0}
        A_POS[$name]=${RS_POS[$name]:-0.5}
        A_SCALE[$name]=${RS_SCALE[$name]:-1}
        S_ALPHA[$name]=${A_ALPHA[$name]}
        S_POS[$name]=${A_POS[$name]}
        S_SCALE[$name]=${A_SCALE[$name]}
        T_ALPHA[$name]=${A_ALPHA[$name]}
        T_POS[$name]=${A_POS[$name]}
        T_SCALE[$name]=${A_SCALE[$name]}
        [[ -n ${RS_HIDDEN[$name]:-} ]] && HIDDEN[$name]=1
    done
    # the player's name is part of the state: `???` versus a real name is a
    # decision the script made above the saved line
    WHO_SPEAKS=""
    draw
}

# ---- saving, and loading onto the line just read ----------------------------
# The scene knows two things a save needs: which file it is running, and which
# line of it it is on.  Both are kept current as the main loop goes; a save
# taken while line N is on screen records N, and loading starts the file at N,
# so the line comes back exactly as it was.
#
# A load is an exec, like `next`, because the state *is* the script: replaying
# from the top with waits off rebuilds the stage in the order it was built the
# first time, which is the only way to be sure it matches.  The replayed frames
# are hidden: the screen goes black for the fast-forward and the saved frame is
# drawn at the end of it.
_save_here() {
    local slot=$1
    [[ -n $SCENE && -n ${ln:-} ]] || return 1
    save_write "$slot" "$SCENE" "$ln" "$PLAYER_NAME" "${MUSIC_NOW:-}" \
        "${CHOICE_ACTION_LINE:-}" "${CHOICE_ACTION_INDEX:-}" "${CHOICE_ACTION_STEP:-}" || return 1
    SAVE_SLOT=$slot
    return 0
}

# Draw the frame again with nothing modal on top of it.
_repaint_frame() {
    printf '%s' "$(_prompt_erase)"
    draw
}

# The prompt owns the keyboard while it is up.  These are the two things it can
# do: save the current line to a slot, or leave this run and start another one
# at a slot.
_prompt_save() {
    local slot freed
    # a cancelled prompt still has to be wiped: the caller asked for the box, and
    # "Cancel" means put the frame back, not leave the panel over the scene
    pick_save_slot || { _repaint_frame; return 0; }
    slot=$REPLY
    if _save_here "$slot"; then
        # say it happened, over the box, for a moment
        printf '%s' "$(_prompt_erase)"
        _notify "Saved to slot $slot"
    fi
    _repaint_frame
    return 0
}

_handle_load() {
    local slot scene line
    pick_load_slot || { _repaint_frame; return 0; }
    slot=$REPLY
    scene=$(save_scene_path "$slot") || { _repaint_frame; return 0; }
    line=$(save_field "$slot" line) || { _repaint_frame; return 0; }
    [[ -r $scene ]] || { warn "save $slot points at a scene that is not here: $scene"; _repaint_frame; return 0; }
    save_restore_poem "$slot" || warn "could not restore poem scores from save $slot"
    music_sfx_finish
    printf '%s' "$(_prompt_erase)"
    draw
    _scene_fade
    cleanup
    trap - EXIT
    set -- --fps "$FPS" --frames "$FRAMES" --move-ms "$MOVE_MS" \
           --appear-ms "$APPEAR_MS" --player "$PLAYER_NAME" \
           --cols "$COLS" --rows "$ROWS" --from-line "$line" --save-slot "$slot"
    (( WAIT )) || set -- "$@" --no-wait
    exec bash "$here/scene.sh" "$@" "$scene"
}

# The button strip, driven by the keyboard.  Left and right walk the three
# buttons, space or enter presses the one that is chosen, and up (or escape)
# puts the focus back on the text.  It is a strip rather than a row of menu
# entries because it belongs to the box: it hangs under the dialogue and goes
# away with it.
BUTTON_SEL=0        # 0 Save, 1 Load, 2 Settings
_button_menu() {
    local k k2 k3 out choice_mode=${1:-0}
    BUTTON_MENU_RESULT=text
    _button_geom
    (( BUTTON_ROW )) || return 0
    local save=$STTY_SAVED
    _tty_raw || return 0
    while :; do
        # redraw just the strip, with the chosen button picked out
        _button_cols
        # Clear only the strip, never the wall or background beyond the box.
        out=$'\e'"[${BUTTON_ROW};${BUTTON_CLEAR_COL}H"$BOX_BODY$(_blank "$BUTTON_CLEAR_LEN")
        local i label col
        for i in 0 1 2; do
            case $i in 0) label=Save; col=$C_SAVE ;; 1) label=Load; col=$C_LOAD ;; *) label=Settings; col=$C_SETTINGS ;; esac
            if (( i == BUTTON_SEL )); then
                out+=$'\e'"[${BUTTON_ROW};${col}H"$BOX_BODY$BOX_UI_TEXT$'\e[1m\e[4m'"$label"$'\e[22m\e[24m'
            else
                out+=$'\e'"[${BUTTON_ROW};${col}H"$BOX_BODY$BOX_BUTTON"$label"
            fi
        done
        printf '%s\033[0m' "$out"
        _prompt_key
        case $REPLY in
            # Escape closes the strip; up does not.  Closing on up made the very
            # first key a player presses after opening the strip (often up, to
            # see what is there) look like the buttons refusing to work.
            escape) break ;;
            up)
                if (( choice_mode )); then BUTTON_MENU_RESULT=choices; music_sfx select1; break; fi
                if (( BUTTON_SEL != 0 )); then music_sfx select1; fi
                BUTTON_SEL=0
                ;;
            # Same click as the title menu, on the same rule: the sound is for
            # moving, so a press at either end of the strip is silent.
            left)
                if (( BUTTON_SEL > 0 )); then BUTTON_SEL=$(( BUTTON_SEL - 1 )); music_sfx select1; fi
                ;;
            right)
                if (( BUTTON_SEL < 2 )); then BUTTON_SEL=$(( BUTTON_SEL + 1 )); music_sfx select1; fi
                ;;
            space|enter)
                music_sfx select2
                STTY_SAVED=$save
                case $BUTTON_SEL in
                    0) _prompt_save ;;
                    1) _handle_load ;;
                    2) _prompt_settings ;;
                esac
                STTY_SAVED=$save
                _tty_raw || break
                ;;
            *) : ;;
        esac
    done
    STTY_SAVED=$save
    _tty_restore
    return 0
}

# The caller already owns the raw terminal; repaint the scene after the modal.
_prompt_settings() {
    _settings_open
    _repaint_frame
}

# One line of text where the box's next line would be.  Used for the little
# confirmations ("Saved to slot 7") that should not need a dialog to dismiss.
_notify() {
    local msg=${1-} row=$(( BOX_T + 2 ))
    printf '%s[%d;%dH%s%s%s%s' "$ESC" "$row" $(( BOX_L + 3 )) \
        "$BOX_BODY$BOX_UI_TEXT" "$msg" "$ESC[0m" "$(_blank 1)"
    sleep 1.2
}

# _real_name NAME -> what to print in the name plate.  "mc"/"me"/"player" is the
# player, who has no sprite and no fixed name.
# Names can be hidden: DDLC shows "???" until someone is introduced, which is
# most of the first act.  Hidden is opt-in -- a scene that never says `veil`
# behaves exactly as it always did -- and `veil` marks a character hidden from
# the start, because the introduction has not happened yet.
declare -A UNVEILED=()
REVEAL="???"

_real_name() {
    local who=${1-}
    case ${who,,} in
        mc|me|player|"${PLAYER_NAME,,}") printf '%s' "$PLAYER_NAME"; return 0 ;;
    esac
    # "Girl 1" is Yuri before the protagonist knows her name.  The plate shows
    # what the script wrote; only the character lookup goes through the alias.
    if [[ -n $who && -n ${DDLC_ALIAS[$who]:-} ]]; then
        printf '%s' "$who"
        return 0
    fi
    # A character with a hidden name speaks as ???.  Narration and anything
    # that is not a character keeps whatever it was given.
    if [[ -n $who && ${UNVEILED[${who,,}]:-} == hidden ]]; then
        printf '%s' "$REVEAL"
        return 0
    fi
    # One canonical spelling on the plate.  A script may write `sayori:` or
    # `Sayori:`, and a scene that mixes them should not show both.
    if [[ -n $who && -d $_SPRITE_DIR/${who,,} ]]; then
        local proper=${who,,}
        printf '%s' "${proper^}"          # sayori -> Sayori
        return 0
    fi
    printf '%s' "$who"
}

_is_character() {
    local who=${1,,}
    [[ -d $_SPRITE_DIR/$who ]]
}

# veil NAME ...    hide the name again (used before an introduction)
# unveil NAME ...  show the real name from here on
v_veil() {
    local who
    for who in "$@"; do
        [[ -n $who ]] || continue
        UNVEILED[${who,,}]=hidden
    done
}
v_unveil() {
    local who
    for who in "$@"; do
        [[ -n $who ]] || continue
        UNVEILED[${who,,}]=shown
    done
}

# hide NAME ...    fade a character out without silencing her, preserving her
# art and position so she can return with `unhide`.
v_hide() {
    local who
    local drew=0
    snapshot
    for who in "$@"; do
        [[ -n $who ]] || continue
        who=$(ddlc_character_of "$who" 2>/dev/null || printf '%s' "$who")
        who=${who,,}
        [[ -n ${A_VAR[$who]:-} ]] && drew=1
        T_ALPHA[$who]=0
        HIDDEN[$who]=1
        [[ ${WHO_SPEAKS:-} == "$who" ]] && WHO_SPEAKS=""
        # the template is what a load restores, and "hidden" is part of it
        RS_ALPHA[$who]=0
        [[ -n ${A_VAR[$who]:-} ]] && RS_HIDDEN[$who]=1
    done
    (( drew )) && tween 220
}

# unhide NAME ...  put a hidden character back where she was.  Fades in rather
# than appearing, because she is coming back into view; `cast` does the same
# thing and also re-lays-out everyone else.
v_unhide() {
    local who changed=0
    # Start every actor at their current state. Without a fresh snapshot, the
    # previous hide's starting alpha can make another character flash back in.
    snapshot
    for who in "$@"; do
        [[ -n $who ]] || continue
        who=$(ddlc_character_of "$who" 2>/dev/null || printf '%s' "$who")
        # Character keys are the sprite folder names, which are lower case.  A
        # script says `unhide Sayori` as often as `unhide sayori`, and matching
        # the two is the difference between her coming back and staying gone.
        who=${who,,}
        [[ -n ${A_VAR[$who]:-} ]] || continue
        changed=1
        unset 'HIDDEN[$who]'
        if (( FASTFORWARD )); then
            # She is being drawn again: full alpha, and not hidden any more.
            # The target has to move too -- the tween below lands her and then
            # records where she landed, so a target still at 0 would write the
            # hidden alpha straight back into the template.
            T_ALPHA[$who]=1
            T_SCALE[$who]=${T_SCALE[$who]:-$SPEAK_IDLE}
            RS_ALPHA[$who]=1
            unset 'RS_HIDDEN[$who]'
            continue
        fi
        T_ALPHA[$who]=1
        T_SCALE[$who]=${T_SCALE[$who]:-$SPEAK_IDLE}
    done
    (( changed )) && tween "$APPEAR_MS"
    return 0
}

# _speaker NAME -- resize the cast for who is talking: she steps up to full size,
# everyone else settles back to idle.  Same animation machinery as everything
# else, so the change is a short slide, not a jump.
_speaker() {
    local who=${1-} name changed=0
    # the player is never on screen, so `mc:` just means "nobody has the floor"
    case ${who,,} in mc|me|player) who="" ;; esac
    # Nobody has the floor: the protagonist is not on screen, and narration has
    # no speaker at all.  Whoever spoke last keeps her full size -- DDLC does not
    # reset the cast to idle on an MC line, only when another girl takes over.
    [[ -z $who ]] && return 0
    # "sayori/3a" and "sayori" are the same character, and "Girl 1" is a name
    # the scene gave to a character it registered with `alias`
    who=$(ddlc_alias_of "$who")
    who=$(ddlc_character_of "$who" 2>/dev/null || printf '%s' "$who")
    who=${who,,}
    ! on_screen "$who" && return 0
    # She keeps the floor across an mc line.  Do not return early on "same
    # speaker" alone: if she spoke, the player spoke, and now she speaks again,
    # WHO_SPEAKS is still her while every scale has already settled -- so the
    # early return would leave her at the size the mc line gave her for the
    # rest of the scene.  Compare the actual sizes instead.
    [[ $who == "$WHO_SPEAKS" && ${A_SCALE[$who]:-1} == 1 ]] && return 0
    WHO_SPEAKS=$who
    snapshot
    for name in "${!A_VAR[@]}"; do
        [[ ${T_ALPHA[$name]:-0} == 0 ]] && continue
        if [[ -n $who && $name == "$who" ]]; then
            T_SCALE[$name]=1
        else
            T_SCALE[$name]=$SPEAK_IDLE
        fi
        [[ ${T_SCALE[$name]} != "${A_SCALE[$name]}" ]] && changed=1
    done
    if (( changed )); then
        tween "$APPEAR_MS"
        SPOKE_DREW=1
    fi
    return 0
}

# show_line NAME TEXT -- put a line up and wait for the reader, DDLC style: the
# script does not advance until space or enter.
# DDLC puts spoken lines in double quotes and leaves narration bare.  A speaker
# is a real character (or the player), so that is the test -- narration has no
# speaker and must not be quoted.
_quote_speech() {
    local who=${1-} text=${2-}
    [[ -n $text ]] || return 1
    [[ -n $who ]] || return 1
    # already quoted by the author: leave it alone
    [[ $text == \"* ]] && return 1
    printf '%s' "\"$text\""
}

# A character can come with a pose and a line (`sayori pose ori16: ...`).  The
# pose has to be in place *before* anything is drawn for that line, or she shows
# up in the old art for a frame.  This only records the change; the caller
# repaints.  Returns 0 when the art actually changed.
_speaking_pose() {
    local who=${1-}
    [[ -n ${SAY_POSE:-} ]] || return 1
    local pose=$SAY_POSE
    who=$(ddlc_alias_of "$who")
    who=$(ddlc_character_of "$who" 2>/dev/null || printf '%s' "$who")
    who=${who,,}
    [[ -n ${A_VAR[$who]:-} ]] || return 1
    local want=$pose
    [[ $pose == */* ]] || want=$who/$pose
    if ! ddlc_resolve_sprite "$want"; then
        warn "pose: no art called '$pose' for $who -- keeping the current one"
        return 1
    fi
    [[ $REPLY == "${A_VAR[$who]}" ]] && return 1
    A_VAR[$who]=$REPLY
    # a replay needs the template kept in step, the same way v_pose does
    (( FASTFORWARD )) && RS_VAR[$who]=$REPLY
    return 0
}

show_line() {
    local quoted
    if quoted=$(_quote_speech "$1" "$2"); then
        set -- "$1" "$quoted"
    fi
    # every line of dialogue puts the box up, and it stays up until something
    # draws a frame without one
    D_SHOWN_NEXT=1
    local posed=0
    _speaking_pose "$1" && posed=1        # record the art before anything paints
    SPOKE_DREW=0
    _speaker "$1"                         # resizes the cast; repaints if it moves
    # A pose change still has to reach the screen when nobody resized, because
    # _speaker only redraws if a scale actually changed.
    (( posed )) && (( ! SPOKE_DREW )) && draw
    # The plate has to be right *before* the text starts typing, or the last
    # speaker's name sits over the animation until the finished frame is
    # painted.  The typewriter only rewrites the rows inside the box, so a
    # change of plate needs a real frame: the new name over an empty box, which
    # the typing then fills in.  Only paid when the plate actually changes.
    local want_plate; want_plate=$(_real_name "${1-}")
    if [[ $want_plate != ${LAST_PLATE_NAME:-} ]]; then
        local -a keep=("${DLG_OVERRIDE[@]}")
        D_WHO=${1-}; D_TEXT=${2-}; D_SHOWN=1
        DLG_OVERRIDE=("")
        draw
        DLG_OVERRIDE=("${keep[@]}")
    fi
    # a motion runs before the text starts, so the hop lands in time with the
    # line appearing rather than after it has been read
    if [[ -n $MOTION ]]; then
        case ${MOTION,,} in
            jump|jumps|hop) v_jump "${1-}" ;;
            *) warn "unknown motion '$MOTION' (try: jumps)" ;;
        esac
        MOTION=""
    fi
    _typewriter "$1" "$2"
    draw_dialogue "$1" "$2"
    _wait_key
    # "she said it and was gone": the line stays on screen while she leaves, so
    # the box does not blink.  A hide, not a leave -- DDLC cuts her out.
    if [[ -n $SAY_HIDE && -n ${1-} ]]; then
        local was=$D_WHO watcher=$D_TEXT
        v_hide "$1"
        D_WHO=$was; D_TEXT=$watcher; D_SHOWN=1
    fi
}

# ---- typewriter -------------------------------------------------------------
# DDLC writes each line out a character at a time and lets a key press finish it.
# Redrawing the whole frame per character would repaint the background hundreds
# of times a line and flicker exactly like the box used to, so only the text rows
# inside the box are rewritten.  The frame, the plate and the stage underneath do
# not change while a line is being typed.
#
# The rows come from the same _dlg_wrap the final frame uses, so what is typed is
# laid out exactly like what stays on screen: no re-wrapping, no shift at the end.
# TYPE_MS is loaded from settings.sh; 0 turns the animation off.

# Rewrite just the text rows, for the given already-wrapped lines.  This has to
# agree with _dialogue_frame row for row, including the padding to the right
# edge. Text starts at BOX_T+1, just below the top row of the panel.
_dlg_text_rows() {
    local row i line seg out="" n=${#DLG_OVERRIDE[@]}
    for (( row = BOX_T + 1; row < BOX_B; row++ )); do
        i=$(( row - BOX_T ))                     # 1..BODY_H-1
        out+=$'\e'"[${row};${BOX_L}H"$BOX_BODY" "
        if (( i <= n )); then
            line=${DLG_OVERRIDE[$(( i - 1 ))]}
            seg=$(( $(_cells "$line") + 2 ))
            out+="  "$BOX_TEXT"$(_dlg_style "$line" "${DLG_ITALIC[$(( i - 1 ))]:-}")"
            (( seg < BODY_W )) && out+=$(_blank $(( BODY_W - seg )))
        else
            out+=$(_blank "$BODY_W")
        fi
        out+=" "
    done
    printf '%s\033[0m' "$out"
}

_typewriter() {
    local who=${1-} text=${2-}
    (( TYPE_MS > 0 )) || return 0
    (( WAIT )) || return 0                  # piped output is never animated
    (( FASTFORWARD )) && return 0           # nor is a replay
    [[ -t 1 ]] || return 0

    # Lay the speech out once, at the final width.  _box_geom needs to know if
    # there is a plate, and _dlg_wrap needs BODY_W, so this mirrors what
    # _dialogue_frame does before it draws anything.
    D_WHO=$who; D_TEXT=$text; D_SHOWN=1
    local plate=0 shown_name
    shown_name=$(_real_name "$who")
    # the plate row is "| " + name + " |", which is name+4 wide.  The rule above
    # it has to be the same width: "+" + dashes + "+".
    (( ${#shown_name} > 0 )) && plate=$(( $(_cells "$shown_name") + 4 ))
    LAST_PLATE_NAME=$shown_name      # what the next line has to compare against
    _box_geom "$plate"
    _dlg_wrap
    DLG_NO_PLATE=$(( plate == 0 ))      # so the typing clears a stale plate
    local -a rows=("${DLG_TOP[@]}")
    local ri total=0 r
    for r in "${rows[@]}"; do total=$(( total + ${#r} )); done
    (( total > 0 )) || return 0

    _tty_raw || return 0
    local save_stty=$STTY_SAVED
    # Clear the old line once, then paint only the next character. Rebuilding
    # every row with multiple subprocesses per character made even a tiny delay
    # many times slower than the slider suggested.
    DLG_OVERRIDE=("")
    _dlg_text_rows
    DLG_OVERRIDE=()
    TYPE_KEY=""
    local line mask n k ch style delay
    printf -v delay '%d.%03d' "$(( TYPE_MS / 1000 ))" "$(( TYPE_MS % 1000 ))"
    for (( ri = 0; ri < ${#rows[@]}; ri++ )); do
        line=${rows[$ri]}; mask=${DLG_ITALIC[$ri]:-}
        for (( n = 0; n < ${#line}; n++ )); do
            if IFS= read -r -s -n1 -t "$delay" k < /dev/tty; then
                TYPE_KEY=$k
                break 2
            fi
            ch=${line:n:1}
            style=$'\e[23m'
            [[ ${mask:n:1} == 1 || $D_SLANT == 1 ]] && style=$'\e[3m'
            printf '\033[%d;%dH%s%s%s%s' "$(( BOX_T + 1 + ri ))" "$(( BOX_L + 3 + n ))" "$BOX_BODY$BOX_TEXT" "$style" "$ch" $'\e[23m'
        done
    done
    STTY_SAVED=$save_stty
    _tty_restore
    DLG_OVERRIDE=()
    return 0
}

# jump CHAR [MS] -- a quick hop: up and back down, once.  DDLC animates her with
# a little bounce when she is excited; at terminal scale that reads as two or
# three frames of vertical travel, and any more than that is a float, not a hop.
v_jump() {
    local name=${1:-} ms=${2:-220}
    (( FASTFORWARD )) && return 0
    name=$(ddlc_character_of "$name" 2>/dev/null || printf '%s' "$name")
    [[ -n ${A_VAR[$name]:-} ]] || return 0
    # Two rows: one is not a hop, it is a shiver.  The first and last frames are
    # deliberately identical to where she already is, so the hop starts and ends
    # on the sprite that is on screen and cannot leave her perched anywhere.
    local up=2 i layer
    local -a dy=(0 "$up" "$up" 0)
    local frames=${#dy[@]}
    snapshot
    for (( i = 0; i < frames; i++ )); do
        # The lift is applied to the row she is *drawn* on, so where she lives
        # between frames is untouched.
        A_BOB[$name]=${dy[i]}
        draw
        sleep "$(awk -v ms="$ms" -v n="$frames" \
            'BEGIN{printf "%.3f", ms / 1000 / n}')"
    done
    A_BOB[$name]=0
    draw
}

# ---- the player's files ----------------------------------------------------
# DDLC deletes .chr files as part of the story, so those are not repo files at
# run time: they live in a working copy the player owns (see lib/filesystem.sh).
# `files` with no argument lists what is still there.
v_files() {
    local a=${1:-} b=${2:-}
    case $a in
        "")
            local one out=""
            for one in $(filesystem_ls); do out+="$one.chr "; done
            printf 'files: %s\n' "${out:-none}"
            ;;
        exists)   filesystem_exists "$b" ;;
        delete)   filesystem_delete "$b" || warn "files: no such file: $b" ;;
        restore)  filesystem_restore ;;
        reset)    filesystem_reset ;;
        write)    filesystem_write "$b" "${3:-}" || warn "files: cannot write $b" ;;
        move)     filesystem_move "$b" "${3:-}" || warn "files: cannot move $b" ;;
        *)        die "files: don't know '$a' (try: files, exists, delete, restore, reset)" ;;
    esac
}
v_resetfiles() { filesystem_restore; }

# read FILE -- show what the file actually is, in the game's own box.  A note
# that was left as base64 reads as a note; a picture says what it is; a
# recording plays if there is anything to play it with.
v_read() {
    local f=${1:-}
    [[ -n $f ]] || die "read wants a file"
    # a bare name means the player's own copy
    if [[ ! -r $f ]]; then
        _ddlc_fs_init || true
        f=$(filesystem_path "${f%.chr}")
    fi
    [[ -r $f ]] || { warn "read: no such file: $1"; return 0; }
    bash "$here/read-chr.sh" --cols "$COLS" --rows "$ROWS" "$f"
    draw
}

# A scene can branch on whether a file is still there -- that is the whole point
# of deleting one.  The rest of the line is another directive, parsed the same
# way as any other:
#
#   files delete sayori
#   ifnot sayori.chr sayori: It's okay, I remember you.
#
v_ifnot() {
    local f=${1:-}
    shift || true
    [[ -n $f ]] || die "ifnot wants a file"
    filesystem_exists "$f" && return 0
    _run_line "$*"
}
v_ifexists() {
    local f=${1:-}
    shift || true
    [[ -n $f ]] || die "ifexists wants a file"
    filesystem_exists "$f" || return 0
    _run_line "$*"
}

# next FILE  (alias `goto`) -- move on to another scene.  The stage fades to
# black, the scene file takes over with a clean screen, and the new background
# fades up: a place in the script to hand over, not a hard cut.
SCENE_NEXT=""
v_next() {
    local to=${1:-}
    [[ -n $to ]] || die "next wants a scene file"
    [[ -r $to ]] || [[ -r $here/scenes/$to ]] || die "next: cannot read scene '$to'"
    SCENE_NEXT=$to
}

# Route directives form a group: only the winner's target is opened. Once it
# matches, stop this scene immediately so later route lines cannot override it.
ROUTE_HANDOFF=0 ROUTE_MISSING_WARNED=0
v_route() {
    local character=${1:-} file=${2:-} winner
    character=${character,,}
    case $character in sayori|natsuki|yuri) ;; *) die "route wants sayori, natsuki or yuri" ;; esac
    [[ -n $file ]] || die "route wants a character and scene file"
    (( FASTFORWARD )) && return 0
    winner=$(poem_result_field winner || true)
    if [[ -z $winner ]]; then
        if (( ! ROUTE_MISSING_WARNED )); then warn "route: no completed poem result"; ROUTE_MISSING_WARNED=1; fi
        return 0
    fi
    [[ $winner == "$character" ]] || return 0
    v_next "$file"
    ROUTE_HANDOFF=1
}

v_playmusic() {
    local track=${1:-}
    [[ -n $track ]] || die "playmusic wants a track number, like 1.02"
    music_play "$track" || die "playmusic: cannot play '$track'"
}
# Opt in for this scene's next handoff only; the next scene decides for itself.
CONTINUE_MUSIC=0 MUSIC_TRANSFER=0
v_continuemusic() { CONTINUE_MUSIC=1; }
v_stopmusic() {
    music_stop
}
v_fadeoutmusic() {
    local ms=${1:-500}
    [[ $ms =~ ^[0-9]+$ ]] || die "fadeoutmusic wants a duration in milliseconds"
    (( FASTFORWARD )) || music_fade "$((10#$ms))"
    music_stop
}

# The poem screen is separate from the normal character cast. Its idle stickers
# retain their own positions so ordinary stage layout never moves them.
_poem_draw() {
    local name path row i=0
    local -a sticker_files=()
    D_SHOWN=0; D_SHOWN_NEXT=0
    draw
    : > "$_plan"
    for name in sayori natsuki yuri; do
        path=${POEM_FILE[$name]:-}
        [[ -n $path ]] || continue
        local lift=${POEM_IDLE_AIR[$name]:-0} stage=${POEM_HOP_STAGE[$name]:-0}
        if (( stage )); then
            path=${POEM_HOP_FILE[$name]:-$path}
            case $stage in 1|3) lift=1 ;; 2) lift=3 ;; esac
        fi
        row=$(( ROWS - FILE_H[$path] + 1 - lift ))
        (( row < 1 )) && row=1
        sticker_files+=("$path")
        i=$(( i + 1 ))
        printf 'sp %d %s %d %d 1 1\n' "$i" "$name" "${POEM_X[$name]}" "$row" >> "$_plan"
    done
    if (( i )); then
        LC_ALL=C awk -v PLAN="$_plan" -v TCOLS="$COLS" -v TROWS="$ROWS" -v NOBG=1 \
            -v HASKEY=1 -v KEYFLOOD=1 -v KEYR=0 -v KEYG=0 -v KEYB=0 \
            -f "$here/lib/render.awk" "$_plan" "${sticker_files[@]}" | tr -d '\036\r\n'
    fi
    _poem_words_draw
}

# The notebook art is drawn 1:1 at 197x55, so these are positions on the
# artwork, not percentages of an arbitrarily large terminal. Four clear rows
# separate each word. Skip anything outside a cropped terminal.
_poem_words_draw() {
    local i row col word colour max_width outline fill left right
    if (( ROWS >= 5 && COLS > 136 )); then
        local display_count=$(( POEM_COUNT + 1 ))
        (( display_count > 20 )) && display_count=20
        printf '\033[5;130H\033[0m\033[38;2;255;255;255m%d/20\033[0m' "$display_count"
    fi
    for (( i=0; i<${#POEM_WORDS[@]}; i++ )); do
        row=$(( 12 + (i % 5) * 5 ))
        if (( i < 5 )); then col=73; max_width=30; else col=108; max_width=29; fi
        (( row <= ROWS && col < COLS )) || continue
        (( max_width > COLS - col - 2 )) && max_width=$(( COLS - col - 2 ))
        (( max_width > 0 )) || continue
        word=${POEM_WORDS[$i]:0:max_width}
        if (( i == POEM_SELECTED )); then
            # Clear the interior too: notebook glyphs in the padding must not
            # show through between the pink frame and the white word.
            left=$(( col - 2 )); right=$(( col + ${#word} + 1 ))
            printf -v fill '%*s' "$(( ${#word} + 2 ))" ''
            printf '\033[%d;%dH\033[0m\033[48;2;0;0;0m%s' "$row" "$(( left + 1 ))" "$fill"
            outline=${fill// /─}
            if (( row > 1 )); then
                printf '\033[%d;%dH\033[0m\033[38;2;255;106;193m┌%s┐' "$(( row - 1 ))" "$left" "$outline"
            fi
            printf '\033[%d;%dH\033[0m\033[38;2;255;106;193m│\033[%d;%dH│' "$row" "$left" "$row" "$right"
            if (( row < ROWS )); then
                printf '\033[%d;%dH\033[0m\033[38;2;255;106;193m└%s┘' "$(( row + 1 ))" "$left" "$outline"
            fi
            colour=$'\e[1m\e[4m\e[38;2;255;255;255m\e[48;2;0;0;0m'
        else
            colour=$'\e[22m\e[38;2;255;255;255m'
        fi
        printf '\033[%d;%dH\033[0m%s%s\033[0m' "$row" "$col" "$colour" "$word"
    done
}

# Draw ten unused words without replacement for this turn. The pool and scores
# are local to v_poem and visible here through Bash's dynamic scoping.
_poem_refresh_words() {
    local word n j pick tmp
    local -a available=()
    for word in "${word_pool[@]}"; do
        [[ -n ${POEM_USED[$word]:-} ]] || available+=("$word")
    done
    POEM_WORDS=()
    n=${#available[@]}
    for (( j=0; j<10 && j<n; j++ )); do
        pick=$(( j + RANDOM % (n - j) ))
        tmp=${available[$j]}; available[$j]=${available[$pick]}; available[$pick]=$tmp
        POEM_WORDS+=("${available[$j]}")
    done
    POEM_SELECTED=-1
}

v_poem() {
    local act=${1:-} name path col=2 width key now next_x right_limit direction changed
    [[ $act == act1 ]] || { warn "poem: unknown variant '$act' (available: act1)"; return 0; }
    (( FASTFORWARD )) && return 0
    local -A POEM_FILE=() POEM_HOP_FILE=() POEM_X=() POEM_WIDTH=()
    local -A POEM_IDLE_AIR=() POEM_DUE=() POEM_HOP_STAGE=() POEM_HOP_DUE=()
    local -A POEM_S=() POEM_N=() POEM_Y=() POEM_USED=()
    local -a POEM_WORDS=() word_pool=()
    local POEM_SELECTED=-1 POEM_COUNT=0 POEM_DONE=0 score_s=0 score_n=0 score_y=0
    local word s n y extra winner hop_path active_hops
    # Each CSV row is word,sayori,natsuki,yuri; validate before arithmetic.
    if [[ -r $here/lib/poemwords.txt ]]; then
        while IFS=, read -r word s n y extra || [[ -n $word ]]; do
            y=${y%$'\r'}
            [[ -n $word && $word != \#* && -z $extra ]] || continue
            [[ $s =~ ^[0-9]+$ && $n =~ ^[0-9]+$ && $y =~ ^[0-9]+$ ]] || continue
            [[ -n ${POEM_S[$word]:-} ]] && continue
            POEM_S[$word]=$((10#$s)); POEM_N[$word]=$((10#$n)); POEM_Y[$word]=$((10#$y))
            word_pool+=("$word")
        done < "$here/lib/poemwords.txt"
    else
        warn "poem: missing word list $here/lib/poemwords.txt"
    fi
    if (( ${#word_pool[@]} < 20 )); then
        warn "poem: need at least 20 distinct scored words"
        return 0
    fi
    _poem_refresh_words
    _now; now=$NOW
    for name in sayori natsuki yuri; do
        path=$_SPRITE_DIR/poems/${name}1.ans
        # Keep the intended slots even if an asset is missing.
        width=16
        if [[ -r $path ]]; then
            _measure "$path"
            width=$(awk -v w="${FILE_W[$path]}" 'BEGIN { printf "%d", w }')
            POEM_FILE[$name]=$path
            hop_path=$_SPRITE_DIR/poems/${name}hop1.ans
            if [[ -r $hop_path ]]; then
                _measure "$hop_path"
                POEM_HOP_FILE[$name]=$hop_path
            else
                warn "poem: missing hop sticker $hop_path -- using idle art"
            fi
        else
            warn "poem: missing sticker $path"
        fi
        POEM_WIDTH[$name]=$width
        case $name in
            sayori)  POEM_X[$name]=$(( col + 5 )) ;;
            natsuki) POEM_X[$name]=$(( col + 10 )) ;;
            yuri)    POEM_X[$name]=$(( col + 20 )) ;;
        esac
        POEM_IDLE_AIR[$name]=0
        POEM_HOP_STAGE[$name]=0
        POEM_HOP_DUE[$name]=0
        # A fresh random deadline for each girl, strictly under 15 seconds.
        POEM_DUE[$name]=$(( now + (200 + RANDOM % 13801) * 1000 ))
        col=$(( col + width + 2 ))
    done
    # The page starts five columns past Yuri's initial right edge.  Leave it
    # untouched even as the girls wander, and also respect the terminal edge.
    local page_left=$(( POEM_X[yuri] + POEM_WIDTH[yuri] + 5 ))
    _poem_draw

    # Capture mode emits a still. Interactive mode stays open until 20 words
    # are chosen; a short timed read lets idle animation and input share a loop.
    (( WAIT )) && [[ -t 1 ]] || return 0
    _tty_raw || return 0
    while :; do
        changed=0
        if IFS= read -r -s -n1 -t 0.05 key < /dev/tty; then
            case $key in
                q|Q) : ;;  # neither key abandons the poem
                $'\e')
                    if read_arrow; then
                        local old_selection=$POEM_SELECTED candidate=$POEM_SELECTED
                        if (( POEM_SELECTED < 0 )); then
                            case $REPLY in
                                up) candidate=$((${#POEM_WORDS[@]} - 1)) ;;
                                *)  candidate=0 ;;
                            esac
                        else
                            case $REPLY in
                                up)    (( POEM_SELECTED % 5 > 0 )) && candidate=$(( POEM_SELECTED - 1 )) ;;
                                down)  (( POEM_SELECTED % 5 < 4 )) && candidate=$(( POEM_SELECTED + 1 )) ;;
                                left)  (( POEM_SELECTED >= 5 )) && candidate=$(( POEM_SELECTED - 5 )) ;;
                                right) (( POEM_SELECTED < 5 )) && candidate=$(( POEM_SELECTED + 5 )) ;;
                            esac
                        fi
                        if (( candidate >= 0 && candidate < ${#POEM_WORDS[@]} && candidate != old_selection )); then
                            POEM_SELECTED=$candidate
                            music_sfx select1
                            changed=1
                        fi
                    fi  # a bare Escape is ignored; arrows still navigate
                    ;;
                ''|' '|$'\r'|$'\n')
                    if (( ! POEM_DONE && POEM_SELECTED >= 0 && POEM_SELECTED < ${#POEM_WORDS[@]} )); then
                        word=${POEM_WORDS[$POEM_SELECTED]}
                        score_s=$(( score_s + POEM_S[$word] ))
                        score_n=$(( score_n + POEM_N[$word] ))
                        score_y=$(( score_y + POEM_Y[$word] ))
                        POEM_USED[$word]=1
                        POEM_COUNT=$(( POEM_COUNT + 1 ))
                        music_sfx select2
                        # Only the girl who earned three points reacts. The
                        # hop overrides the visible idle hop, but not its timer.
                        winner=""
                        if (( POEM_S[$word] == 3 )); then winner=sayori
                        elif (( POEM_N[$word] == 3 )); then winner=natsuki
                        elif (( POEM_Y[$word] == 3 )); then winner=yuri
                        fi
                        if [[ -n $winner && -n ${POEM_FILE[$winner]:-} ]]; then
                            _now
                            POEM_HOP_STAGE[$winner]=1
                            POEM_HOP_DUE[$winner]=$(( NOW + 140000 ))
                        fi
                        if (( POEM_COUNT == 20 )); then
                            if ! poem_write_result "$score_s" "$score_n" "$score_y"; then
                                poem_clear_result || true
                                warn "poem: could not save scores"
                            fi
                            POEM_DONE=1
                            POEM_SELECTED=-1
                        else
                            _poem_refresh_words
                        fi
                        changed=1
                    fi
                    ;;
            esac
        fi
        _now; now=$NOW
        for name in sayori natsuki yuri; do
            [[ -n ${POEM_FILE[$name]:-} ]] || continue
            # The word reaction has its own clock: rise one row, reach three,
            # fall one, then land. Idle timing continues independently.
            if (( POEM_HOP_STAGE[$name] && now >= POEM_HOP_DUE[$name] )); then
                POEM_HOP_STAGE[$name]=$(( POEM_HOP_STAGE[$name] + 1 ))
                (( POEM_HOP_STAGE[$name] > 3 )) && POEM_HOP_STAGE[$name]=0
                POEM_HOP_DUE[$name]=$(( now + 140000 ))
                changed=1
            fi
            (( now >= POEM_DUE[$name] )) || continue
            if (( POEM_IDLE_AIR[$name] )); then
                POEM_IDLE_AIR[$name]=0
                POEM_DUE[$name]=$(( now + (200 + RANDOM % 13801) * 1000 ))
            else
                # An idle timer firing during a word hop still moves one
                # column, but cannot add a small jump on top of the big one.
                if (( POEM_HOP_STAGE[$name] )); then
                    direction=$(( (RANDOM % 2) * 2 - 1 ))
                else
                    direction=$(( (RANDOM % 2) * 4 - 2 ))
                fi
                right_limit=$(( page_left - POEM_WIDTH[$name] ))
                (( right_limit > COLS - POEM_WIDTH[$name] )) && right_limit=$(( COLS - POEM_WIDTH[$name] ))
                (( right_limit < 1 )) && right_limit=1
                next_x=$(( POEM_X[$name] + direction ))
                if (( next_x < 1 || next_x > right_limit )); then
                    next_x=$(( POEM_X[$name] - direction ))
                fi
                (( next_x < 1 )) && next_x=1
                (( next_x > right_limit )) && next_x=$right_limit
                POEM_X[$name]=$next_x
                if (( POEM_HOP_STAGE[$name] )); then
                    POEM_DUE[$name]=$(( now + (200 + RANDOM % 13801) * 1000 ))
                else
                    POEM_IDLE_AIR[$name]=1
                    POEM_DUE[$name]=$(( now + 220000 ))
                fi
            fi
            changed=1
        done
        (( changed )) && _poem_draw
        if (( POEM_DONE )); then
            active_hops=0
            for name in sayori natsuki yuri; do
                (( POEM_HOP_STAGE[$name] )) && active_hops=1
            done
            if (( ! active_hops )); then
                music_sfx_finish
                _tty_restore
                return 0
            fi
        fi
    done
}

# ---- poses ------------------------------------------------------------------
# A character's art is a set of variants, so a "pose" is just swapping which
# variant is in the slot.  `cast natsuki` puts whatever natsuki/ resolves to on
# screen; `pose natsuki HandsOnWaist2` swaps her art without her moving.
#
# The swap keeps her position, her alpha and her scale: only the picture
# changes.  If she is on screen it is a redraw, not a re-entrance.
# alias DISPLAY CHARACTER -- "Girl 1" is Yuri until the protagonist is told her
# name.  Everything else -- the art, the pose, the scale when she speaks, the
# save/restore -- goes by the character, so this is the only place the two
# names have to meet.
v_alias() {
    local display=${1-} who=${2-}
    if [[ -z $display || -z $who ]]; then
        warn "alias wants: alias DISPLAY CHARACTER (like: alias Girl 1 yuri)"
        return 0
    fi
    ddlc_alias_set "$display" "$who"
}

v_pose() {
    local name=${1:-} variant=${2:-}
    [[ -n $name && -n $variant ]] || die "pose wants CHAR POSE, like: pose natsuki HandsOnWaist2"
    # In an explicit template the pose is applied when she is drawn; putting it
    # through tween/snapshot here would overwrite a target state being built up
    # for a character who is not on screen yet.
    if [[ -n ${POSE_TEMPLATE[$name]:-} ]]; then
        PENDING_POSE[$name]=${variant}
        return 0
    fi
    # A hidden character is still on stage -- she has art, a place and a size,
    # she is just not drawn.  `hide`, `pose`, `unhide` is a sequence a scene
    # writes on purpose (change the art while she is off screen), so a pose set
    # while she is hidden must land on her, not be queued as "for when she walks
    # on".  That queue is for characters who have not been cast at all.
    local who; who=$(ddlc_alias_of "$name")
    who=$(ddlc_character_of "$who" 2>/dev/null || printf '%s' "$who")
    who=${who,,}
    if [[ -n ${A_VAR[$who]:-} ]]; then
        local want=$variant
        [[ $variant == */* ]] || want=$who/$variant
        if ! ddlc_resolve_sprite "$want"; then
            (( $? == 2 )) && die "pose: '$want' is ambiguous: $(printf '%s ' $REPLY)"
            warn "pose: no art called '$variant' for $name -- keeping the current one"
            return 0
        fi
        A_VAR[$who]=$REPLY
        # A change of art does not move her, so the animation has nothing to
        # tween -- but a target state that has not landed yet is still the
        # target state.  snapshot() would reset it to whatever is on screen and
        # throw the rest of a `cast`, `place`, `pose` sequence away.
        if (( FASTFORWARD )); then
            RS_VAR[$who]=$REPLY
            return 0
        fi
        # A batch postpones painting until all visible pose changes are applied.
        if [[ -z ${HIDDEN[$who]:-} ]]; then
            if (( ${POSE_BATCH:-0} )); then POSE_BATCH_DIRTY=1; else draw; fi
        fi
        return 0
    fi
    if ! on_screen "$name"; then
        # She is not drawn yet -- hidden, or not cast at all.  Remember the pose
        # and apply it when she appears, instead of throwing it away: a scene
        # often says `pose` just before she walks on.
        local want=$variant
        [[ $variant == */* ]] || want=$name/$variant
        if ! ddlc_resolve_sprite "$want"; then
            (( $? == 2 )) && die "pose: '$want' is ambiguous: $(printf '%s ' $REPLY)"
            warn "pose: no art called '$variant' for $name -- keeping the current one"
            return 0
        fi
        PENDING_POSE[$name]=$REPLY
        return 0
    fi
    # let the resolver accept a bare pose name as well as character/pose
    local want=$variant
    [[ $variant == */* ]] || want=$name/$variant
    if ! ddlc_resolve_sprite "$want"; then
        (( $? == 2 )) && die "pose: '$want' is ambiguous: $(printf '%s ' $REPLY)"
        warn "pose: no art called '$variant' for $name -- keeping the current one"
        return 0
    fi
    A_VAR[$name]=$REPLY
    if (( ${POSE_BATCH:-0} )); then POSE_BATCH_DIRTY=1; else draw; fi
}

# Each triplet is a normal pose operation, including missing-art warnings,
# hidden actors and replay state, but the entire group gets only one repaint.
v_pose_group() {
    local POSE_BATCH=1 POSE_BATCH_DIRTY=0
    while (( $# >= 3 )); do
        v_pose "$1" "$3"
        shift 3
    done
    if (( POSE_BATCH_DIRTY && ! FASTFORWARD )); then draw; fi
    return 0
}

v_pause() {
    local ms=${1:-400}
    (( FASTFORWARD )) && return 0
    sleep "$(awk -v m="$ms" 'BEGIN{printf "%.3f", m / 1000}')"
}

# a character's art can be drawn at the wrong size relative to the others; this
# sets her base scale for the rest of the scene (does not affect anyone else)
v_scale() {
    local name=${1:-} sc=${2:-1}
    [[ -n $name ]] || die "scale wants a character"
    if [[ $sc == *% ]]; then sc=$(awk -v n="${sc%\%}" 'BEGIN{printf "%.4f", n / 100}'); fi
    ddlc_resolve_sprite "$name" || die "no such sprite: $name"
    # keyed by the sprite path too, so `scale sayori/3a 60%` and a bare
    # `scale sayori 60%` behave the same for the art they name
    BASE_SCALE[$name]=$sc
    BASE_SCALE[$(ddlc_character_of "$REPLY")]=$sc
    BASE_SCALE[$REPLY]=$sc
}

v_clear() { clear_cast; BG=""; CUTSCENE_NAME=""; CUTSCENE_FRAME=0; CUTSCENE_RETURN_BG=""; D_WHO=""; D_TEXT=""; D_SHOWN=0; D_SHOWN_NEXT=0; printf '%s[H%s[2J' "$ESC" "$ESC"; }
v_allhide() { clear_cast; }

# ---- dialogue box ----------------------------------------------------------
# A drawn rectangle, not a sprite: the nameplate is white and the dialogue
# body is pink. Both are filled through their edges, with no outline.
#
# The name plate sits *above* the centered box, which keeps the background
# visible on both sides and sits low above the bottom of the screen.
DIALOG_H=7        # inside rows; the panel adds a top and bottom row
DIALOG_WIDTH_PERCENT=65
DIALOG_BOTTOM=1   # background rows kept clear underneath: right on the floor
BOX_BODY=$'\e[48;2;255;182;215m'
BOX_TEXT=$'\e[38;2;255;255;255m'
BOX_UI_TEXT=$'\e[38;2;55;22;46m'
BOX_BUTTON=$'\e[38;2;145;25;90m'
PLATE_BG=$'\e[48;2;255;255;255m'
PLATE_TEXT=$'\e[38;2;55;22;46m'

_blank() { local n=${1:-0} out=""; while ((n-- > 0)); do out+=" "; done; printf '%s' "$out"; }
# Erase a row back to the terminal's own colours.  Writing black-background
# spaces instead would smear a black bar across the background art, which is
# exactly what the plate used to do.
_erase_w() { local n=${1:-0}; printf '%s[0m%s[K' "$ESC" "$ESC"; }

# cells, not bytes: a scene may use non-ASCII in a name or a line
_cells() {
    local n=0 ch
    while IFS= read -r -n1 ch; do [[ -n $ch ]] && n=$((n + 1)); done < <(printf '%s' "$1")
    printf '%s' "$n"
}

# _cut STR N MODE -> the first N cells (MODE=head) or everything after them
_cut() {
    local str=$1 want=$2 mode=${3:-head} n=0 ch out=""
    while IFS= read -r -n1 ch; do
        [[ -z $ch ]] && continue
        if (( n < want )); then
            [[ $mode == head ]] && out+=$ch
        else
            [[ $mode == tail ]] && out+=$ch
        fi
        n=$(( n + 1 ))
    done < <(printf '%s' "$str")
    printf '%s' "$out"
}

# _box_geom PLATE_W -> the geometry everything else reads
#   BOX_L BOX_R BOX_T BOX_B   the frame, inclusive
#   BOX_W                     its width in cells; *every* row is this wide
#   BODY_L BODY_R BODY_W      the inside
#   BODY_H                    inside rows
#   PLATE_W                   plate inner width, clamped to what fits
#   PLATE_T NAME_T            the plate's rule, and the name's row
_box_geom() {
    local pw=${1:-0} room width
    # Keep the strip of three buttons usable on narrow terminals, while making
    # the panel proportionally narrower on normal and large screens. Never
    # write the last terminal column, which can trigger an unwanted wrap.
    width=$(( COLS * DIALOG_WIDTH_PERCENT / 100 ))
    (( width < 23 )) && width=23
    (( width > COLS - 1 )) && width=$(( COLS - 1 ))
    BOX_L=$(( (COLS - width) / 2 + 1 ))
    BOX_R=$(( BOX_L + width - 1 ))
    (( BOX_R >= COLS )) && { BOX_R=$(( COLS - 1 )); BOX_L=$(( BOX_R - width + 1 )); }
    BOX_W=$(( BOX_R - BOX_L + 1 ))
    BODY_L=$(( BOX_L + 1 ))
    BODY_R=$(( BOX_R - 1 ))
    BODY_W=$(( BODY_R - BODY_L + 1 ))

    # The plate costs two rows above the frame (its rule, then the name).  Its
    # rows are always reserved, even for a line with no name: keeping the frame
    # in one place matters more than the two rows, and a box that grows and
    # shrinks -- and moves its own rules -- between lines is worse than a gap.
    PLATE_H=2
    room=$(( ROWS - DIALOG_BOTTOM - 2 - PLATE_H ))
    BODY_H=$DIALOG_H
    (( room < BODY_H )) && BODY_H=$room
    (( BODY_H < 1 )) && BODY_H=1
    # PLATE_H rows of plate sit above the frame
    BOX_T=$(( ROWS - DIALOG_BOTTOM - BODY_H - 1 ))
    (( BOX_T < 1 + PLATE_H )) && BOX_T=$(( 1 + PLATE_H ))
    (( BOX_T < 1 )) && BOX_T=1
    BOX_B=$(( BOX_T + BODY_H + 1 ))
    (( BOX_B > ROWS )) && BOX_B=$ROWS

    # The plate is two rows above the frame: its rule, then the name.  There is
    # deliberately no rule *under* the name, so the box below opens into it.
    PLATE_T=$(( BOX_T - PLATE_H ))
    NAME_T=$(( PLATE_T + 1 ))
    PLATE_W=$pw
    (( PLATE_W > BODY_W - 2 )) && PLATE_W=$(( BODY_W - 2 ))
}

# The little strip of buttons in the box: Save, Load, Settings.  They live on
# the last text row inside the frame, right-aligned and small, because the box
# already reaches the bottom of the screen -- there is no row under it to put
# them on, and they are furniture *of the dialogue*, not of the room.
BUTTON_ROW=0
BOX_T=0 BOX_B=0 BOX_L=1 BOX_R=2 BOX_W=2 BODY_W=0
_button_geom() {
    # the last text row: the frame's bottom rule is BOX_B, so this is one above
    BUTTON_ROW=$(( BOX_B - 1 ))
    (( BUTTON_ROW > BOX_T + 1 )) || BUTTON_ROW=0
}
_buttons() { printf 'Save  Load  Settings'; }
# _button_cols -> C_SAVE C_LOAD C_SETTINGS (the first column of each label)
_button_cols() {
    local w=20
    C_SAVE=$(( BOX_R - w ))
    C_LOAD=$(( C_SAVE + 6 ))
    C_SETTINGS=$(( C_LOAD + 6 ))
    (( C_SAVE < BOX_L + 1 )) && { C_SAVE=$(( BOX_L + 1 )); C_LOAD=$(( C_SAVE + 6 )); C_SETTINGS=$(( C_LOAD + 6 )); }
    BUTTON_CLEAR_COL=$(( C_SAVE - 1 ))
    (( BUTTON_CLEAR_COL < BOX_L + 1 )) && BUTTON_CLEAR_COL=$(( BOX_L + 1 ))
    # Preserve the panel's rightmost edge and never erase the stage outside it.
    BUTTON_CLEAR_LEN=$(( BOX_R - BUTTON_CLEAR_COL ))
}

# paint the strip.  Printed to stdout by the caller's frame, like the box.
_buttons_frame() {
    (( D_SHOWN )) || return 0
    _button_geom
    (( BUTTON_ROW )) || return 0
    _button_cols
    local out=""
    # Clear the strip to the same pink as the box, not the old black.
    out+=$'\e'"[${BUTTON_ROW};${BUTTON_CLEAR_COL}H"$BOX_BODY$(_blank "$BUTTON_CLEAR_LEN")
    out+=$'\e'"[${BUTTON_ROW};${C_SAVE}H"$BOX_BUTTON"Save"
    out+=$'\e'"[${BUTTON_ROW};${C_LOAD}H"$BOX_BUTTON"Load"
    out+=$'\e'"[${BUTTON_ROW};${C_SETTINGS}H"$BOX_BUTTON"Settings"
    printf '%s\033[0m' "$out"
}

# draw_dialogue [NAME] [TEXT] -- paint the box over the scene.  With no
# arguments it re-paints the line already up, so a redraw during an animation
# does not wipe the dialogue.
draw_dialogue() {
    if (( $# > 0 )); then D_WHO=${1-}; D_TEXT=${2-}; D_SHOWN=1; D_SHOWN_NEXT=1; fi
    _dialogue_frame
}

# Repaint the plate rows with the background, so a line with no speaker does not
# leave two blank rules cut across the art.  The stage is already cached as a
# stream of "cursor move + row" writes, so the right rows are lifted out of it
# rather than re-rendering the whole background.
#
# Printed to stdout; the caller appends it to its frame.
_plate_clear_bg() {
    local row
    # draw() calls this before anything has needed the box, so the geometry may
    # not have been computed yet -- with `set -u` that is not a missing plate,
    # it is an error printed onto the art.  Work it out instead of assuming.
    [[ -n ${PLATE_T:-} && -n ${BOX_T:-} ]] || _box_geom "${PLATE_W:-0}"
    (( ${PLATE_T:-0} >= 1 && ${BOX_T:-0} > ${PLATE_T:-0} )) || return 0
    # The cache holds one line per terminal row, each opening with its own
    # cursor move.  Re-emitting a row means re-emitting its line *minus* the
    # background's trailing "ESC (SO) newline" (the renderer's "stop scrolling"
    # marker), because the frame this is spliced into is one flat write with no
    # line breaks in it.  That marker is two separate bytes -- ESC then SO --
    # and splitting the line on ESC hides the SO, so it is dropped explicitly
    # rather than left behind to be glued onto the next escape.  A stray ESC
    # followed by "[33;1H" is not a cursor move, it is the literal text
    # "31;1H" printed into the middle of the art.
    if [[ -z $BG || ! -s $_plan.bg ]]; then
        # no background to restore: blank to the terminal's own colours
        for (( row = PLATE_T; row < BOX_T; row++ )); do
            printf '%s[%d;1H%s' "$ESC" "$row" "$(_erase_w)"
        done
        return 0
    fi
    local esc=$ESC so=$'\016' l h
    while IFS= read -r l; do
        [[ -n $l ]] || continue
        # strip the trailing stop-scrolling marker, if this row has one
        [[ ${l: -1} == "$so" ]] && l=${l%?}
        [[ ${l: -1} == "$ESC" ]] && l=${l%?}
        # take the row number from the line's leading cursor move
        h=${l%%H*}
        [[ $h == "$esc["* ]] || continue
        row=${h#"$esc["}
        row=${row%%;*}
        [[ $row =~ ^[0-9]+$ ]] || continue
        # Drop the pen to the terminal's defaults before the row.  The stage
        # carries foreground colours only -- it never sets a background -- so
        # without this the row inherits whatever background the *previous* frame
        # left behind, which is the plate's black.  That is the black rectangle:
        # the art was repainted, on top of a black backdrop.
        (( row >= PLATE_T && row < BOX_T )) && printf '%s[0m%s' "$esc" "$l"
    done < "$_plan.bg"
}

# Wrap the current speech into DLG_TOP, applying the fixed height.  Split out of
# _dialogue_frame so the typewriter can reuse exactly the same layout instead of
# wrapping the text a second time and disagreeing with itself.
_dlg_wrap() {
    local wrapw=$(( BODY_W - 4 ))
    (( wrapw < 1 )) && wrapw=1
    local -a words=() masks=() lines=() line_masks=()
    local raw=${D_TEXT//$'\t'/ } plain="" mask="" ch tail state=0 i
    # Only paired asterisks are markup. A lone asterisk stays literal. Keep a
    # parallel style mask so markers consume no display width or typing time.
    for (( i=0; i<${#raw}; i++ )); do
        ch=${raw:i:1}
        if [[ $ch == '*' ]]; then
            tail=${raw:i+1}
            if (( state )); then state=0; continue
            elif [[ $tail == *'*'* ]]; then state=1; continue
            fi
        fi
        plain+=$ch; mask+=$state
    done
    local w="" wm="" cur="" cm="" gap
    for (( i=0; i<${#plain}; i++ )); do
        ch=${plain:i:1}
        if [[ $ch == [[:space:]] ]]; then
            if [[ -n $w ]]; then words+=("$w"); masks+=("$wm"); w=""; wm=""; fi
        else
            w+=$ch; wm+=${mask:i:1}
        fi
    done
    [[ -n $w ]] && { words+=("$w"); masks+=("$wm"); }
    for (( i=0; i<${#words[@]}; i++ )); do
        w=${words[i]}; wm=${masks[i]}
        # A long word is split into full-width pieces, without losing styles.
        while (( ${#w} > wrapw )); do
            if [[ -n $cur ]]; then lines+=("$cur"); line_masks+=("$cm"); cur=""; cm=""; fi
            lines+=("${w:0:wrapw}"); line_masks+=("${wm:0:wrapw}")
            w=${w:wrapw}; wm=${wm:wrapw}
        done
        [[ -n $w ]] || continue
        if [[ -z $cur ]]; then
            cur=$w; cm=$wm
        elif (( ${#cur} + 1 + ${#w} <= wrapw )); then
            gap=0
            [[ ${cm: -1} == 1 && ${wm:0:1} == 1 ]] && gap=1
            cur+=" $w"; cm+="$gap$wm"
        else
            lines+=("$cur"); line_masks+=("$cm"); cur=$w; cm=$wm
        fi
    done
    [[ -n $cur ]] && { lines+=("$cur"); line_masks+=("$cm"); }
    local room=$(( BODY_H - 1 ))
    (( room < 1 )) && room=1
    if (( ${#lines[@]} > room )); then
        lines=("${lines[@]:0:room}"); line_masks=("${line_masks[@]:0:room}")
        lines[$((room - 1))]+="..."; line_masks[$((room - 1))]+="000"
    fi
    DLG_TOP=("${lines[@]}"); DLG_ITALIC=("${line_masks[@]}")
}

# Emit only the visible characters, changing SGR italic when the mask changes.
# D_SLANT keeps the existing whole-line `slanted` directive working too.
_dlg_style() {
    local text=${1-} mask=${2-} out="" i want active=0
    for (( i=0; i<${#text}; i++ )); do
        want=${mask:i:1}; [[ $want == 1 || $D_SLANT == 1 ]] && want=1 || want=0
        if (( want != active )); then
            if (( want )); then out+=$'\e[3m'; else out+=$'\e[23m'; fi
            active=$want
        fi
        out+=${text:i:1}
    done
    (( active )) && out+=$'\e[23m'
    printf '%s' "$out"
}

declare -a DLG_TOP=() DLG_OVERRIDE=() DLG_ITALIC=()

# the box as a string, for callers that are assembling a frame
_dialogue_frame() {
    (( D_SHOWN )) || return 0
    (( ROWS >= 10 && COLS >= 24 )) || return 0
    # The box has to be in every frame: each frame repaints the background
    # underneath it, so anything skipped here shows last frame's stage through
    # the hole.  What stops it flickering is that the box is part of the same
    # single write as everything else, not that it is skipped.

    local out="" plate=0 shown_name
    shown_name=$(_real_name "$D_WHO")
    # the plate row is "| " + name + " |", which is name+4 wide.  The rule above
    # it has to be the same width: "+" + dashes + "+".
    (( ${#shown_name} > 0 )) && plate=$(( $(_cells "$shown_name") + 4 ))
    LAST_PLATE_NAME=$shown_name      # what the next line has to compare against
    _box_geom "$plate"
    # no room for a plate above the frame (a very short terminal): drop it
    # rather than push the name into the box or off the screen
    (( plate > 0 && PLATE_T < 1 )) && { plate=0; PLATE_W=0; }
    # The plate rows are already repainted with the stage by draw(), before the
    # cast goes down -- see the note there.  All that is left here is the plate
    # itself; repainting the rows at this point would paint over the characters.

    local -a lines=()
    if (( ${#DLG_OVERRIDE[@]} > 0 )); then
        # the typewriter passes in the same lines, partly revealed
        lines=("${DLG_OVERRIDE[@]}")
    else
        _dlg_wrap "$(_real_name "$D_WHO")"
        lines=("${DLG_TOP[@]}")
    fi

    local row i seg line

    # A one-row white nameplate sits directly above the dialogue panel.
    # Everything beyond PLATE_W stays as stage art, not a white bar.
    if (( plate > 0 && PLATE_W >= 2 )); then
        local plate_name plate_pad=2 plate_room
        (( PLATE_W < 4 )) && plate_pad=1
        plate_room=$(( PLATE_W - plate_pad * 2 ))
        plate_name=$(_cut "$shown_name" "$plate_room" head)
        out+=$'\e'"[${NAME_T};${BOX_L}H"$PLATE_BG$(_blank "$PLATE_W")
        out+=$'\e'"[${NAME_T};$(( BOX_L + plate_pad ))H"$PLATE_BG$PLATE_TEXT"$plate_name"
    fi

    # Every row is exactly BOX_W cells.  Getting this wrong is invisible on the
    # left and glaring on the right: the rules stop short and the right wall
    # looks like it drifts outwards.
    for (( row = BOX_T; row <= BOX_B; row++ )); do
        out+=$'\e'"[${row};${BOX_L}H"$BOX_BODY
        if (( row == BOX_T || row == BOX_B )); then
            out+=$(_blank "$BOX_W")
        else
            i=$(( row - BOX_T ))       # 1..BODY_H
            if (( i <= ${#lines[@]} )); then
                line=${lines[$(( i - 1 ))]}
                seg=$(( $(_cells "$line") + 2 ))
                out+="   "$BOX_TEXT"$(_dlg_style "$line" "${DLG_ITALIC[$(( i - 1 ))]:-}")"
                (( seg < BODY_W )) && out+=$(_blank $(( BODY_W - seg )))
                out+=" "
            else
                out+=" $(_blank "$BODY_W") "
            fi
        fi
    done
    # The strip of buttons hangs off the bottom text row of the box, and is
    # emitted here so that every paint of the box carries it -- a frame, the end
    # of a typewriter line, a repaint after a dialog closes.  Painting it
    # separately means the next box paint wipes it.
    out+=$(_buttons_frame)
    printf '%s\033[0m' "$out"
}

# ---- main ------------------------------------------------------------------
_plan=$(mktemp "${TMPDIR:-/tmp}/ddlc-scene.XXXXXX") || die "cannot create a temp file"
cleanup() {
    if (( MUSIC_TRANSFER )); then music_sfx_quit; else music_quit; fi
    rm -f "$_plan" "$_plan.bg" "$_plan.bg.key" "$_plan.bgplan" "$_plan.cutsceneplan" "$_plan.cutsceneblank"
    _tty_restore
    printf '%s[0m%s[?25h' "$ESC" "$ESC"
    tput cnorm 2>/dev/null || true
    # the warnings held back during the scene, once the screen is the terminal's
    # again and they cannot land on top of a frame
    if (( ${#WARNINGS[@]} )); then
        local w
        for w in "${WARNINGS[@]}"; do printf 'scene.sh: %s\n' "$w" >&2; done
        WARNINGS=()
    fi
    return 0
}
trap cleanup EXIT

if [[ -t 1 ]]; then
    printf '%s[?25l' "$ESC"
    printf '%s[H%s[2J' "$ESC" "$ESC"
fi

# ---- run -------------------------------------------------------------------
# One directive.  A function, not a loop body, because a directive can hold
# another one: `ifnot sayori.chr sayori: It's okay, I remember you.` runs a line
# when a file is gone, and that line has to be parsed exactly like any other.
_run_line() {
    local line=$1
    line=${line%%#*}
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    [[ -n $line ]] || return 0
    if [[ $line =~ ^choice[[:space:]]+(.+)$ ]]; then
        _choice_add "${BASH_REMATCH[1]}"
        return 0
    fi
    local _popup_re='^popup[[:space:]]+(title|body|buttons?):[[:space:]]*(.*)$'
    if [[ $line =~ $_popup_re ]]; then
        _scene_popup_add "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
        return 0
    fi
    # Explicit narration takes precedence over all speaker/pose shorthand.
    # Colons (and even "pose" or <aliases>) inside its text are just prose.
    if [[ $line =~ ^(text|say)[[:space:]]*:[[:space:]]*(.*)$ ]]; then
        v_text "${BASH_REMATCH[2]}"
        return 0
    fi
    if [[ ${line,,} =~ ^text[[:space:]]+ ]]; then
        v_text "${line#*[[:space:]]}"
        return 0
    fi
    if [[ ${line,,} =~ ^slanted[[:space:]]+ ]]; then
        v_slanted "${line#*[[:space:]]}"
        return 0
    fi
    # "Girl 1<yuri> pose yuri2: ...", and "Girl 1<yuri>: ..." -- a display name
    # with the character it stands for in angle brackets.  This is the same
    # thing as a separate `alias Girl 1 yuri` line, written where it is needed,
    # and it has to be read before anything splits the line on ':' or on
    # whitespace, or "Girl 1<yuri>" is taken for the name.
    # The pattern lives in a variable on purpose.  Written inline, the "<(" in
    # it is read by bash's lexer as the start of a process substitution, and
    # what reaches the matcher is /dev/fd/63/dev/fd/62 -- the line then falls
    # through to "name: text" and the whole thing becomes the speaker's name.
    # Only the name half of the line can carry it: the text has its own
    # brackets (`<mc>` for the player, `<name>` for a saved name), and those
    # are substitutions, not aliases.
    local _alias_re='^([^<]*)<([A-Za-z0-9_/]+)>(.*)$'
    local _head=${line%%:*}
    if [[ $_head == *"<"* && $line =~ $_alias_re ]]; then
        local _display=${BASH_REMATCH[1]} _who=${BASH_REMATCH[2]}
        ddlc_alias_set "$_display" "$_who"
        # and for this line, speak through the character: the rest is a normal
        # directive (` pose yuri2: text` or `: text`).  The display name stays
        # the speaker -- the alias table is what tells the stage, the pose and
        # the save file that it is yuri talking.
        local _rest=${BASH_REMATCH[3]}
        _rest=${_rest# }
        if [[ $_rest == pose[[:space:]]* ]]; then
            local _pose_re='^pose[[:space:]]+([^:[:space:]]+)[[:space:]]*:[[:space:]]*(.*)$'
            if [[ $_rest =~ $_pose_re ]]; then
                _run_line "$_display pose ${BASH_REMATCH[1]}: ${BASH_REMATCH[2]}"
                return 0
            fi
        fi
        if [[ $_rest == :* ]]; then
            _run_line "$_display: ${_rest#: }"
            return 0
        fi
        _run_line "$_display$_rest"
        return 0
    fi
    # "sayori pose ori18 hide: Yes!  Let's go~!" -- a pose, the line, and she
    # is gone.  Read before the plain pose form below, which would take "hide"
    # for a motion modifier and swallow the line.
    local _posehide_re='^(.+?)[[:space:]]+pose[[:space:]]+([^:[:space:]]+)[[:space:]]+hide:[[:space:]]*(.*)$'
    if [[ $line =~ $_posehide_re ]]; then
        SAY_POSE_NEXT=${BASH_REMATCH[2]}
        SAY_HIDE_NEXT=1
        v_say "${BASH_REMATCH[1]}: ${BASH_REMATCH[3]}"
        return 0
    fi
    # "natsuki pose HandsOnWaist2: Not like I made it for you!" -- a pose change
    # and her line on one line.  This has to be matched before the plain
    # "name: text" shorthand, or the whole thing would be read as her name.
    # The name may have spaces in it -- "Girl 1 pose yuri2: ..." -- so it is
    # taken as everything before the first " pose " rather than a word.
    local _saypose_re='^(.+?)[[:space:]]+pose[[:space:]]+([^:]+):[[:space:]]*(.*)$'
    if [[ $line =~ $_saypose_re ]]; then
        # the pose is applied by show_line before it paints, so she never shows
        # up in the old art
        # "sayori pose ori18 jumps: ..." -- the word after the pose is a motion
        # modifier, not part of the pose name.  (No `local` here: this is the
        # main loop, not a function.)
        POSE_TAIL=${BASH_REMATCH[2]}
        SAY_POSE_NEXT=${POSE_TAIL%% *}
        MOTION_NEXT=""
        [[ $POSE_TAIL == *" "* ]] && MOTION_NEXT=${POSE_TAIL#* }
        v_say "${BASH_REMATCH[1]}: ${BASH_REMATCH[3]}"
        return 0
    fi
    if [[ $line =~ ^([A-Za-z0-9_]+)[[:space:]]+behind[[:space:]]+([A-Za-z0-9_]+)$ ]]; then
        v_behind "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
        return 0
    fi
    if [[ $line =~ ^([A-Za-z0-9_]+)[[:space:]]+hide:[[:space:]]*(.*)$ ]]; then
        SAY_HIDE_NEXT=1
        v_say "${BASH_REMATCH[1]}: ${BASH_REMATCH[2]}"
        return 0
    fi
    # Two or more CHAR pose POSE triplets, with no dialogue, share one redraw.
    local _pose_group_re='^([A-Za-z0-9_]+[[:space:]]+pose[[:space:]]+[^:[:space:]]+[[:space:]]+)+[A-Za-z0-9_]+[[:space:]]+pose[[:space:]]+[^:[:space:]]+$'
    if [[ $line =~ $_pose_group_re ]]; then
        local -a _pose_group=()
        read -r -a _pose_group <<< "$line"
        v_pose_group "${_pose_group[@]}"
        return 0
    fi
    if [[ $line =~ ^([A-Za-z0-9_]+)[[:space:]]+pose[[:space:]]+([^:[:space:]]+)([[:space:]]+([^:[:space:]]+))?$ ]]; then
        v_pose "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
        case "${BASH_REMATCH[4]:-}" in
            "") ;;
            jump|jumps|hop) v_jump "${BASH_REMATCH[1]}" ;;
            *) warn "unknown motion '${BASH_REMATCH[4]}' (try: jumps)" ;;
        esac
        return 0
    fi
    if [[ $line == *:* && $line != bg* && $line != cast* ]]; then
        v_say "$line"        # "name: text" shorthand
        return 0
    fi
    verb=${line%% *}
    # A script is written by a person.  `Unhide Sayori` and `unhide sayori` mean
    # the same thing, and the error message should not be the thing that teaches
    # it.  Character names are already matched case-insensitively.
    verb=${verb,,}
    rest=""
    [[ $line == *" "* ]] && rest=${line#* }
    # shellcheck disable=SC2086
    case $verb in
        bg)       v_bg $rest ;;
        cutscene) v_cutscene $rest ;;
        cast)     v_cast $rest ;;
        place)    v_place $rest ;;
        move)     v_move $rest ;;
        appear)   v_appear $rest ;;
        leave)    v_leave $rest ;;
        enter)    v_enter $rest ;;
        exit)     v_exit $rest ;;
        intrude)  v_intrude $rest ;;
        stopintrude) v_stopintrude $rest ;;
        say)      v_say "$rest" ;;
        text)     v_text "$rest" ;;
        slanted)  v_slanted "$rest" ;;
        pause)    v_pause $rest ;;
        clear)    v_clear ;;
        allhide)  v_allhide ;;
        scale)    v_scale $rest ;;
        playmusic)  v_playmusic $rest ;;
        continuemusic) v_continuemusic ;;
        fadeoutmusic) v_fadeoutmusic $rest ;;
        stopmusic)  v_stopmusic ;;
        poem)       v_poem $rest ;;
        route)      v_route $rest ;;
        unveil)     v_unveil $rest ;;
        veil)       v_veil $rest ;;
        hide)       v_hide $rest ;;
        unhide)     v_unhide $rest ;;
        pose)       v_pose $rest ;;
        alias|aliases)   v_alias $rest ;;
        unalias)    DDLC_ALIAS=() ;;
        jump)       v_jump $rest ;;
        files)      v_files $rest ;;
        ifnot)      v_ifnot $rest ;;
        ifexists)   v_ifexists $rest ;;
        read)       v_read $rest ;;
        next|goto)  v_next $rest ;;
        *)        die "line $ln: don't know '$verb' (try --verbs)" ;;
    esac
}

ln=0
_rs_reset
while IFS= read -r line || [[ -n $line ]]; do
    ln=$((ln + 1))
    # Consecutive popup lines form one modal. Flush before changing replay
    # state or executing the next directive, including for a blank line.
    _popup_line=${line#"${line%%[![:space:]]*}"}
    [[ $_popup_line =~ ^popup[[:space:]]+(title|body|buttons?): ]] || _scene_popup_flush
    [[ $_popup_line =~ ^choice[[:space:]]+ ]] || _choice_flush
    (( ROUTE_HANDOFF || CHOICE_HALT )) && break
    # A load starts the file at a line: everything above it is still *run*, with
    # waits off and the screen held still, because the state at the saved line
    # is the accumulation of every directive before it.  Skipping them would
    # mean unserialising the stage, and an unserialiser that drifts out of step
    # with the renderer is a class of bug that never fully goes away.
    if (( SCENE_START && ln < SCENE_START )); then
        FASTFORWARD=1
    elif (( SCENE_START )); then
        # The line we were loaded onto: stop replaying, wipe the frames the
        # replay would have drawn, and put the restored stage up.  Everything
        # above this line has been folded into the template; this is it becoming
        # the screen.
        FASTFORWARD=0
        SCENE_START=0
        # A scene can inherit music from its predecessor without a playmusic
        # directive of its own. Restore the saved track after replay, including
        # silence when that is what the slot recorded.
        if [[ -n $SAVE_SLOT ]] && saved_music=$(save_field "$SAVE_SLOT" music); then
            if [[ -n $saved_music ]]; then
                music_play "$saved_music" || warn "could not restore saved music '$saved_music'"
            elif [[ -n $MUSIC_NOW ]]; then
                music_stop
            fi
        fi
        if [[ -t 1 ]]; then printf '%s[H%s[2J' "$ESC" "$ESC"; fi
        _rs_apply
        _repaint_frame
    fi
    _run_line "$line"
    (( ROUTE_HANDOFF )) && break
done < "$SCENE"
_scene_popup_flush
_choice_flush

# ---- hand over to the next scene ------------------------------------------
# `next FILE` at the end of a scene is where it continues.  Blink out through
# black, wipe the screen and start the next file fresh, so the handover reads as
# a cut between scenes rather than a background change within one.
if [[ -n $SCENE_NEXT ]]; then
    [[ -r $SCENE_NEXT ]] || SCENE_NEXT=$here/scenes/$SCENE_NEXT
    _scene_fade
    if [[ -t 1 ]]; then printf '%s[H%s[2J' "$ESC" "$ESC"; fi
    # Keep the same mpv process and socket through exec: no restart, seek or
    # fade. Normal cleanup still runs when there is no live track to transfer.
    if (( CONTINUE_MUSIC )) && [[ -n $MUSIC_NOW && -n $MUSIC_PID && -S $MUSIC_SOCK ]] && kill -0 "$MUSIC_PID" 2>/dev/null; then
        export _DDLC_HANDOFF_MUSIC_PID=$MUSIC_PID _DDLC_HANDOFF_MUSIC_SOCK=$MUSIC_SOCK
        export _DDLC_HANDOFF_MUSIC_TRACK=$MUSIC_NOW _DDLC_HANDOFF_MUSIC_VOL=$MUSIC_VOL
        MUSIC_TRANSFER=1
    fi
    cleanup
    trap - EXIT
    set -- --fps "$FPS" --frames "$FRAMES" --move-ms "$MOVE_MS" \
           --appear-ms "$APPEAR_MS" --player "$PLAYER_NAME" \
           --cols "$COLS" --rows "$ROWS"
    (( WAIT )) || set -- "$@" --no-wait
    # the run continues in the next file, and so does the slot it was loaded
    # from: Save after a scene change must still offer the same default
    [[ -n $SAVE_SLOT ]] && set -- "$@" --save-slot "$SAVE_SLOT"
    exec bash "$here/scene.sh" "$@" "$SCENE_NEXT"
fi

if [[ -t 1 ]]; then sleep 0.3; fi
exit 0
