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
that move slide rather than jump.

You should not need `scale` at all: layout measures the *ink* in each `.ans`
(padding excluded), so every sprite appears at its real size next to the others.
`--scale` in the argument list and `scale CHAR N` in a scene remain for art that
is exported at the wrong size.

## Poem screen

`poem act1` opens the Act 1 poem screen using the current background and music.
It shows three wandering idle stickers and ten randomly chosen words in two
columns. Arrow keys highlight words; Enter and Space do not choose one yet.
The screen stays open until the player quits with q or Escape; word scoring
and the 20-word ending are not implemented yet. In `--no-wait` or non-terminal
capture mode it draws once and returns. Other act variants are reserved for later.

## Dialogue

`name: text` puts a line up in the box and **waits for space or enter** before
the next directive runs.  `text ...` is the same without a name plate.  Other
keys do nothing, so a stray press cannot skip a line; `q` or escape leaves.

Pass `--no-wait` to play the whole scene through without stopping, which is what
you want when capturing frames.

## The title screen

`scripts/title.sh` is a program, not a scene: it draws the title art, runs the
menu, asks for the player's name and then starts `first-scene-act1.txt` with
`--player NAME`.  `first-scene-act1.txt` is a placeholder -- replace its body and
the title screen needs no changes.

Any `mc: ...` line shows the player's name in the name plate.
