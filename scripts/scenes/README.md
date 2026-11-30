# Scenes

Each file here is a scene script for `scripts/scene.sh`.  Run one with:

    ./scripts/scene.sh scripts/scenes/act1-clubroom.txt

`./scripts/scene.sh --verbs` lists everything a scene file can say.

The idea is that a scene file is *dialogue plus staging*, and nothing else --
no coordinates, no frame counts, no animation code.  `cast` declares who is on
screen and the runtime works out where they stand and how they move:

    bg clubroom
    cast natsuki sayori          # a pair: natsuki left, sayori right
    natsuki: What's your problem?!
    cast sayori natsuki          # they swap -- both slide
    sayori: Nothing~ I just find it interesting.
    intrude sayori left          # in from the left, and stays

Characters are positioned by how many of them are on screen, the way DDLC does
it: one is centred, two are left and right, three fill left/centre/right, four
spread across.  Adding or removing one re-places everyone else, and the ones
that move slide rather than jump. When someone `intrude`s, visible characters
move a little away from her entrance side (as far as the screen permits), then
return when `stopintrude` is used. A new `cast` layout replaces those positions.

Use `sayori behind natsuki` when both characters are visible to slide Sayori
slightly to Natsuki's left and deliberately draw her behind Natsuki. They stay
in that arrangement until the cast is laid out again; a missing or hidden
character produces a warning and the scene continues.

You should not need `scale` at all: layout measures the *ink* in each `.ans`
(padding excluded), so every sprite appears at its real size next to the others.
`scripts/appear.sh --scale` and the scene directive `scale CHAR N` remain
available for art that is exported at the wrong size.

## Scene and background transitions

`bg NAME` crossfades from the previous background into the new one, keeping the
cast and dialogue in place. `next FILE` fades the whole current scene to black,
then fades in the next scene. Save replay and `--no-wait` skip animations.

## Cutscenes

Put numbered frames in `cutscenes/NAME/1.ans`, `2.ans`, and so on:

    cutscene natsukifirstact1
    text ...
    cutscene progress
    natsuki: Dialogue continues over the new frame.
    bg clubroom
    cutscene end

Starting a cutscene clears the cast like `cast none` and fades in frame 1.
`cutscene progress` crossfades the current and next frame over about 0.25
seconds plus rendering time. Dialogue and staging work normally on top.
`cutscene end` clears the cast and fades to the background from before the
cutscene. A `bg NAME` inside the cutscene queues that background instead, without
changing the visible frame; `bg none` queues an empty stage. `clear` ends the
cutscene and clears the stage immediately. Missing art warns and leaves the
current image or queued background in place. Saves replay the frame and queued
background changes to reconstruct the current image.

## Choices

Put a question and its options on consecutive `choice` lines:

    choice text: Who should I show my poem to first?
    choice Sayori=_text I'll show Sayori first._ _continuemusic_ _next sayori-poem1-natsukiver.txt_
    choice Natsuki=_text Natsuki goes first._ _next natsuki-poem1-natsukiver.txt_

The question appears in the dialogue box. The centered choices have a fixed
width, reduced only when necessary to fit a narrow dialogue box. Choices start
unfocused; press Up to enter them, Up/Down to move, and Space/Enter to open the
selected commands in order, as ordinary scene lines. Each command is enclosed
in underscores, separated by whitespace. Underscores within words or filenames
are allowed; an underscore followed by whitespace ends the command. Older
`choice LABEL=FILE` options still open a scene directly. Down
from the last choice enters Save/Load/Settings; Up from the buttons returns to
the choices. Escape stops selecting without choosing. A missing destination
warns without crashing. Saving at the menu returns to the complete choice
menu; saving within a selected sequence resumes that command and replays earlier
commands to restore the stage. Noninteractive capture shows the menu without selecting anything.

## Reading poems

Use `readpoem sayoripoem1.txt` to show `scripts/lib/poems/sayoripoem1.txt`.
The first line chooses the music, using the ordinary music syntax; everything
following it is the poem (including blank lines between stanzas):

    playmusic 1.04 variant sayori

    Dear Sunshine

    The way you glow through my blinds in the morning

The reader plays `sfx/pageflip.ogg`, fades the dialogue out and shows the poem
in black on a white page. Space or Enter finishes reading, fading the page out
and the dialogue back in; Up/Down scrolls when the page is too short. The poem
music fades out and the previous track is
restored afterwards (or silence, if no music was playing). The previous track
restarts when restored. Missing poems or music warn without stopping the scene.

## Music

Use `playmusic 1.04 variant sayori` to use the track in
`music/variants/sayori/`; variant names are also preserved in saves and scene
handoffs. Use `playmusic 1.02` to start a track, `stopmusic` for an abrupt cut, or
`fadeoutmusic` to fade it out and stop over 500 milliseconds. An optional
millisecond duration overrides the default, for example `fadeoutmusic 250`.
The next scene command runs after the fade completes.

To keep the current track playing without restarting across a scene transition,
write `continuemusic` before `next`:

    playmusic 1.02
    continuemusic
    next third-scene-act1.txt

This applies to that handoff only. Without it, music stops at the transition as
usual. In the next scene, the same `playmusic` track continues; a different
track or `stopmusic`/`fadeoutmusic` changes or stops it normally.

## Scene popups

Consecutive `popup` lines create one pink popup; a blank line or another
command ends the group. A title and body are both optional, and long text wraps.
Titles are centered above the body, with a blank row between them. Buttons
are centered at the bottom, with space between choices. Colors are optional
(default white) and go at the end of each line:

    popup title: It's time to write a poem!<black>
    popup body: Pick words your favorite club member will like.<black>
    popup buttons: OK=close<white>

Supported colors are black, white, red, green, blue, pink, purple and yellow.
Space or Enter activates the selected button; `=close` closes the popup. A
popup without buttons also closes with Space or Enter. For multiple buttons,
separate `label=action` entries with commas and use arrows to select one;
`close` is currently the supported action. In replay, earlier popups are skipped.

## Poem screen

`poem act1` opens the Act 1 poem screen using the current background and music.
It shows three wandering idle stickers and ten randomly chosen words in two
columns. Arrow keys highlight a word; Enter or Space chooses it, adds its three
scores and presents new words. The girl who gets three points hops using her
reaction sticker; her idle movement can still happen during that hop. After 20
choices the scene continues once the reaction lands. q and Escape do not quit
the poem screen. In `--no-wait` or non-terminal capture mode it draws once and
returns without recording a result. Other act variants are reserved for later.

The latest completed Act 1 poem's scores and winner are saved under
`filesystem/game/poem-act1.txt` (or `DDLC_FS_DIR/game/poem-act1.txt`). They
survive scene changes, and save slots snapshot and restore them. A new game
clears them. Each completed poem replaces the previous poem's result; ties go
to Sayori, then Natsuki, then Yuri for now.

Use `route` for the scene following a poem, with one line per possible winner:

    route natsuki third-scene-natsuki-day-1.txt
    route yuri third-scene-yuri-day-1.txt
    route sayori third-scene-sayori-day-1.txt

Only the winning route is opened, and it takes over immediately like `next`.
If no poem has been completed, the runner warns and continues instead.

## Dialogue

`name: text` puts a line up in the box and **waits for space or enter** before
the next directive runs.  `text ...` is the same without a name plate.  Other
keys do nothing, so a stray press cannot skip a line; `q` or escape leaves.
To change several poses at once, put multiple `CHAR pose POSE` groups on one
line. They are applied before a single redraw, rather than one at a time:

    natsuki pose y18 monika pose mon7 yuri pose ylookhand sayori pose say7

Hidden characters keep the new pose for when they reappear; an unavailable
pose warns and leaves that character unchanged, without blocking the others.

Put `*asterisks*` around a word or phrase to display just that part in italics;
a lone unmatched asterisk is shown literally. `slanted ...` italicizes the
whole narration line.

Pass `--no-wait` to play the whole scene through without stopping, which is what
you want when capturing frames.

## The title screen

`scripts/title.sh` is a program, not a scene: it draws the title art, runs the
menu, asks for the player's name and then starts `first-scene-act1.txt` with
`--player NAME`. The first scene continues into the clubroom and walk-home
scenes, then `poem-day1.txt` and `fourth-scene-act1.txt`. The fourth scene
selects a fifth-scene route based on the poem winner. Natsuki's route reaches
the poem-sharing choice; the individual poem-sharing scenes and the Sayori
and Yuri fifth-scene routes are not yet added.

Any `mc: ...` line shows the player's name in the name plate.
