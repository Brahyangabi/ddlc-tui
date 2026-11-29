# ddlc-tui

DDLC (Doki Doki Literature Club) recreated as a terminal program: the girls and
the backgrounds are truecolor `.ans` art, rendered cell by cell.

## Status

Concept stage. Two sprites and one background so far:

| | |
|---|---|
| `sprites/natsuki/Turnedaway3.ans` | Natsuki, turned away (75x38) |
| `sprites/sayori/3a.ans` | Sayori (75x38), same canvas as Natsuki |
| `bgs/clubroom.ans` | the clubroom (197x55) |

```sh
./scripts/appear.sh --list              # what sprites there are
./scripts/appear.sh sayori              # pick her by name
./scripts/appear.sh natsuki --bg bgs/clubroom.ans   # in the clubroom
./scripts/appear.sh --static > shot.ans # just the settled frame, for piping
./scripts/appear.sh --help              # every knob
```

`-f`/the first bare word takes a path or a name: a character (`sayori`), a file
stem (`3a`) or both (`sayori/3a`). A stem that names sprites in more than one
character is refused with the candidates rather than picking one.

**Sizes.** The `.ans` files are exported on the same 75x38 canvas, but each one
is mostly transparent padding around the drawing. Layout works from the *ink* --
the box the character actually occupies -- not the file, so the canvas size never
decides how big she looks. A 34-cell-wide Sayori and a 41-cell-wide Natsuki sit
side by side at their true proportions, and two of them fit across an 80-column
terminal. `--scale` (and `scale CHAR N` in a scene) still exists if art is
exported at the wrong size; it multiplies the footprint, and the little pop-in
zoom (`-s`/`-e`) rides on top of it.

Requirements: a truecolor (24-bit) terminal, `bash` 4+, `awk`, `tput`, and
`mpv` for the soundtrack. Everything except mpv ships with a normal Linux
install; `mpv` is a package away (`apt install mpv`) and is only needed for
sound — the game runs silently without it, and says so once on stderr.

`scripts/tests/music-test.sh` checks the audio against a strict stand-in for mpv
(`scripts/tests/stub-mpv`), which rejects options mpv would reject and models the
playlist rule below. It cannot hear anything, but it catches the two audio bugs
that actually happened: commands real mpv refuses, and a cue that disturbs the
music.

The music is driven over mpv's IPC socket by a single long-lived player
process, which is what lets a track fade out instead of being cut. `socat`,
`nc` or `python3` is used to talk to it, whichever is present; `python3` is
preferred, purely because the other two stall waiting for a reply.

## Title screen

```sh
./scripts/title.sh
```

On startup, `startscreens/teamsalvato.ans` appears for about 2.5 seconds, then
fades out; `startscreens/warning.ans` fades in for about 3 seconds and fades
out before the title art fades in. If an intro asset is missing, the game warns
and skips that screen. `--no-wait` skips the startup sequence for captures.

The menu sits down the left side: **New Game**, **Load Game**, **Settings**,
**Help**, **Close**. Arrow keys move, space or
enter chooses.  Nothing is selected at first -- down lands on New Game, up lands
on Close -- and the list does not wrap.  Only the selected entry is drawn bright
and bold.

The art is 197x55 cells and is always drawn 1:1.  Scaling it came out glitchy --
half-cell braille art does not take kindly to resampling -- and letterboxing or
stretching it looks like a bug, so it is not scaled at all.  On a smaller window
it is simply cropped, and because that is a real loss, `title.sh` says so first
and asks before taking the screen over:

```
  This terminal is 173x42 cells.
  The title screen was drawn at 197x55, so it will be cropped
  and the menu may be cramped.

  Continue anyway? [y/N]
```

Answering no leaves the shell untouched.

Every move between menu entries plays `sfx/select1.ogg`.  Choosing an entry does
not -- the click belongs to moving, not to confirming -- and pressing up at the
top or down at the bottom is silent too, because the selection did not move.
Drop a different sound in and it is picked up by name; `sfx/select1.ogg` is the
only cue wired up so far.

Cues are their own short-lived mpv process, deliberately not the music player.
mpv's `append-play` only starts a new file when nothing is playing, so a cue
pushed into the looping music's playlist just queues up and is never heard.

The title theme (`music/1.01 ...`) starts before the startup cards, so it is
already playing when the title art appears. Choosing New Game fades
it out over a second, then the scene takes over -- the scene decides what plays
next, so a scene with no `playmusic` in it opens in silence.

**New Game** opens a name prompt: up to 15 characters, letters and digits and
basic punctuation, no spaces.  Space or enter confirms; down moves to the OK row
and up comes back to typing.  The name goes to `scene.sh --player NAME`, and any
line written as `mc: ...` in a scene shows it in the name plate:
`PLAYER_NAME` reaches the dialogue box and nothing else.  New Game then runs
`scripts/scenes/first-scene-act1.txt`, which is a placeholder for now.

**Help** opens `https://doki-doki-literature.club/README.html` with whichever
browser launcher exists (`xdg-open`, `open`, `sensible-browser`, `x-www-browser`).
If none of them work, Help turns red instead of failing silently.

**Load Game** opens the saved-slot picker. **Settings**, also available from
the dialogue box, opens a pink panel with Text Speed, Music Volume, Sound
Volume and Mute All. Use up/down to choose a label; press space or enter to
adjust a slider with left/right, then press it again to finish. Mute All toggles
with space or enter. Escape exits adjustment first, then closes the panel. The
right column is a display, not a separate selection. Settings are saved in
`filesystem/game/settings` (or under `DDLC_FS_DIR`) and apply across runs.
**Close** leaves the game.

## Scenes

`scripts/scene.sh` runs a scene file: dialogue plus staging, no coordinates and
no frame counts.

```sh
./scripts/scene.sh scripts/scenes/act1-clubroom.txt
./scripts/scene.sh --verbs          # everything a scene file can say
```

```
bg clubroom
cast natsuki sayori            # a pair: natsuki left, sayori right
natsuki: What's your problem?!
cast sayori natsuki            # they swap sides -- both slide
sayori: Nothing~ I just find it interesting.
intrude sayori left            # in from the left, beat, back out
playmusic 1.03                 # the number in music/, not the whole filename
```

The screen is a *state*: a background plus a set of characters, each with a
position, a scale and an alpha.  `cast` declares the state and the runtime
animates the difference between the old one and the new one -- arrivals fade in,
departures fade out, anyone whose place changed slides.  Positions come from how
many characters are on screen, the way DDLC lays them out: one centred, two
left/right, three left/centre/right, four spread.

Names are matched without case: `unhide Sayori` and `unhide sayori` are the same
instruction, because a script is prose and prose capitalises names.  (This used
to bite: a capitalised `unhide` quietly found nobody, so the character stayed
invisible with her name in the plate.)

`bg NAME` moves to another room.  The old art dims out to black and the new one
lights up from it, 0.7s in all -- `BG_FADE_MS` in `scripts/scene.sh`.  The mix
is driven by the clock rather than by a frame count: a frame is a full re-render
of the room, so on a wide terminal a fixed number of frames and a fixed sleep
adds up to a fade that visibly overruns.  Asking for a background that does not
exist fades the old one out and leaves a dark stage, with a warning at the end
of the scene, rather than cutting.

### Music

`playmusic NN` plays `music/NN*.ogg` -- the number is the key, so `playmusic
1.03` finds `1.03 Dreams Of Love and Literature.ogg` and the title is only
decoration.  Tracks loop forever.

- **`playmusic`** starts a track with no fade-in.  If one is already playing it
  fades out over a second first, and the new one starts at full volume once that
  is done -- DDLC does not crossfade, so neither does this.  Asking for the track
  that is already playing does nothing, so a loop in a scene cannot restart it.
- **`fadeoutmusic`** fades the current track to silence and stops it, taking
  500 milliseconds by default. Use `fadeoutmusic 250` for a 250ms fade, for
  example. It finishes before the next scene command runs.
- **`stopmusic`** stops dead, no fade.  That is the point of it: the abrupt
  silences in DDLC are deliberate.

The fade length is one second; `DDLC_MUSIC_FADE` takes milliseconds if a scene
wants it longer or shorter.  Sound is optional throughout: with no `mpv`, or no
`music/` folder, the game runs silently and says so once.

### Poses and names

Art lives in `sprites/<character>/<pose>.ans`, so a pose is just another file.
`cast natsuki` uses her default pose; `pose` swaps her art in place without
moving her, and can carry her line at the same time:

```
cast natsuki sayori
natsuki: I'm normal.
natsuki pose HandsOnWaist2
natsuki pose HandsOnWaist2: It's not like I made it for you!
```

The last one changes the pose and says the line in the same breath, the way DDLC
does.  A character with several poses still resolves by name; the default is a
file called `default.ans` if there is one, else the first alphabetically.  To
decide deliberately, symlink `default.ans` to the pose you want.

Names can be hidden, which is how DDLC keeps everyone anonymous through the
first act:

```
veil sayori natsuki        # they speak as ??? until introduced
cast natsuki sayori
natsuki: Who are you?
sayori: Ehehe~
unveil sayori              # her real name from here on
```

Hiding is opt-in: a scene that never says `veil` shows real names exactly as
before.

A hidden *name* and an invisible *character* are two separate things, and a
scene usually wants both at once.  `hide` takes someone off the stage without
silencing her, so a voice can arrive from off screen -- Sayori calling from the
corridor before she has ever been seen:

```
cast natsuki
veil sayori
hide sayori                # not on screen; still able to talk
sayori: Heeeeeeeyyy!!
mc: ...who was that?
unveil sayori
sayori: It is me, Sayori!  # still off screen, now named
cast natsuki sayori        # and now she walks into the room
```

The name plate and the sprite are independent, so all four combinations work:
on stage and named, on stage and `???`, off stage and named, off stage and
`???`.  `hide` removes her at once rather than fading -- someone out of sight is
not something to animate.  `leave` is still the one that fades.

### The player's files

`filesystem/characters/*.chr` are the four files DDLC deletes as part of the
story -- and each is what that character actually left behind:

| file | what it is |
|---|---|
| `sayori.chr` | Ogg Vorbis, a voice recording |
| `natsuki.chr` | a JPEG |
| `monika.chr` | a PNG |
| `yuri.chr` | base64, a long note |

A deleted file that comes back on restart is not deleted, and the repo cannot
be the place they live: `git checkout` would restore them.  So `filesystem/` is
the **master copy** -- pristine, versioned, the thing you ship -- and on first
run those files are copied into a working directory the player owns:

```
~/.local/share/ddlc-tui/characters/*.chr    the files, as they are now
```

`DDLC_FS_DIR` overrides the location.  Everything the game does happens in that
copy, so `files delete sayori` removes her for good, across restarts, and the
master copy in the repo is never touched.

```sh
scripts/scene.sh --verbs | grep -A3 files
```

```
files                       list what is still there
files exists sayori         the exit status is the answer
files delete sayori         gone, and it stays gone
files restore               bring back everything deleted
files reset                 throw the working copy away entirely
ifnot sayori.chr DIRECTIVE  run DIRECTIVE only if she is gone
ifexists sayori.chr ...     ...only if she is still there
read yuri.chr               read a file in the dialogue box
```

`read` works out what the file is from its bytes rather than its name: a note
pages in the box the way the note should be read, a picture says what it is,
a recording plays if there is anything to play it with.  Long notes page with
space, `q` leaves.

`scripts/scenes/files-demo.txt` walks through all of it.  `scripts/tests/files-test.sh`
checks the part that is easy to break by accident: that a delete survives a
restart, and that the repo's copies do not.

### Fades, hops and moving on to the next scene

A background change is a cross-fade: the old art darkens towards the new one
and the new one paints itself in, rather than one picture being swapped for
another.  The colours are mixed per cell -- the art is braille, so there is no
alpha to interpolate -- which reads as the lights going down on one room and up
on the next.  `DDLC_BG_FADE` is not a setting; the length is `BG_FADE_MS` in
`scene.sh` if it ever needs tuning.

A scene can hand over to another file:

```
text Sayori, full of energy, swings open the classroom door.
next second-scene-act1.txt
```

The stage fades to black, the screen is cleared, and the next file starts fresh
with its own background, cast and music.  A path works too, so a scene can live
outside `scripts/scenes/`.

Two small things a scene written from the game wants:

```
sayori pose ori18 jumps: Yes!  Let's go~!    # a hop, then the line
sayori hide: Yes!  Let's go~!                # the line, and she is gone
```

`jumps` is a motion word after the pose, not part of the pose name; without one
the pose is applied silently.  The hop is two rows and three frames -- any more
reads as floating, and one row reads as a shiver.  `hide:` keeps the line on
screen while she leaves, so the box does not blink.

`pose` also works while a character is hidden, which is how a pose change is
staged off screen: `hide sayori`, `pose sayori ori16`, `unhide sayori`.  She
comes back in the new art.

### Outlined-text experiment

`scripts/outline-preview.sh` shows a standalone pixel-font experiment with
white text outlined in black on pink and white text outlined in purple on a
white nameplate. It uses truecolor half-block cells and requires ImageMagick
(`convert`) with the DejaVu Sans font, plus a terminal at least 80 columns
wide. Press any key to leave. This is a preview only: the normal dialogue and
its typewriter still use terminal text, and the game does not require
ImageMagick.

### The dialogue box

Dialogue is drawn by the runtime, not by an `.ans` sprite: a box in a terminal
should look like the terminal.  It is DDLC's shape, built out of cells and rules
-- a wide black panel with a pink outline, floating about ten columns in from
each side and sitting low, one row off the floor, with a smaller white-outlined
name plate above it butted onto its top-left corner.

```
+---------+
| natsuki |
+---------+-------------------------+
|                                   |
|  What's your problem?!            |
|                                   |
|                                   |
+-----------------------------------+
```

Every row of the frame is the same width, which matters more than it sounds:
a row one cell short is invisible on the left and glaring on the right, because
the side walls stop lining up.  The plate is dropped rather than overlapped when
the terminal is too short to fit a row above the box.

Long lines wrap on words inside the box and are clipped to its fixed height, so
the scene behind it is never resized.  `--no-wait` turns off the key gate, and
piped output skips it automatically so frames can be captured.

Whoever is talking steps up to full size and everyone else settles back to 0.94,
the way DDLC shrinks the characters who are not speaking.  Nothing has the
floor on an `mc:` line or on `text`, so the last girl to speak keeps her full
size -- she only shrinks when a *different* girl talks.

The name plate is the speaker's alone.  Narration has no name, so the plate is
cleared for the line; the two rows it occupies are still reserved, because a box
that grows, shrinks and moves its own rules between lines is worse than a gap.  Their feet stay on the
floor while they resize -- the sprite is anchored by its lowest drawn row, not by
its file's bounding box.

Characters talk in double quotes; narration does not.  This is DDLC's rule and
the runtime applies it, so scene files never type the quotes themselves:

```
sayori: Heeeeeeeyyy!!      ->  | sayori |  "Heeeeeeeyyy!!"
text The classroom is empty. ->             The classroom is empty.
mc: ...who was that?        ->  | MC |      "...who was that?"
```

A line that is already quoted is left alone, so `sayori: "Hi"` is not doubled.
The player counts as a speaker, which is why `mc:` gets quotes and `text` does
not -- in DDLC the first-person narration is bare and everyone's speech,
including the protagonist's, is quoted.

Lines are typed out a character at a time.  Only the rows inside the box are
rewritten while it types: the frame, the plate and the stage underneath do not
change, so this is one small write per character rather than a full repaint, and
it does not reintroduce the flicker the box used to have.  Pressing a key
while a line is typing finishes it and stops there; the next press advances, the
way the game behaves. The Settings text-speed slider sets the per-character
delay (default 10% / 10ms per character, fastest disables typing). `DDLC_TYPE_MS` can override the
initial delay for a process; changing the slider applies the new value. The animation is skipped entirely when the
output is piped or the terminal is not interactive, which is what keeps the
renderer testable.

Scripts stop at every line: `say`/`text` draw the box and wait for **space** or
**enter** before the next directive.  Other keys are ignored, so a stray press
cannot skip a line; `q` or escape leaves the scene.

Scene files can point at art that is not drawn yet.  A missing background or
pose prints a warning naming what is absent and carries on -- the background
comes up empty, the character keeps her current art -- instead of ending the
run, because a script gets written before every file exists.  Art can also live
outside the repo: `DDLC_ROOT=/path/to/art ./scripts/scene.sh scene.txt` looks for
`bgs/`, `sprites/`, `music/` and `sfx/` there instead.

`scripts/lib/render.awk` is the frame composer: it takes a plan (a background
plus N sprites with positions, scales and alphas) and draws one composited
frame.  That is the piece `appear.sh` did not have -- it could only draw one
sprite -- and it is what makes a scene possible at all.

## How the appear animation works

In DDLC a character `FadeIn`s and is a touch larger while she has the floor.
Two problems in a terminal, and how `scripts/appear.sh` handles them:

**Fading.** A terminal cell has one foreground and one background colour, so a
sprite cannot be alpha-blended against the pixels behind it like a png can. But
these sprites are drawn as solid braille cells, so the fade can still be a real
one: every cell's colour is multiplied by the frame's alpha. At `--gamma 0.8`
the last frames land gently instead of snapping to full brightness.

**Getting bigger.** Nearest-neighbour resampling anchored at her feet, so she
grows upward from her spot instead of sliding or cropping her shoes. Defaults
are `0.94` → `1.06` over 24 frames at 30fps (~0.8s), which reads as "slightly
bigger" rather than a zoom effect. The default is the snappier `-e 1 -n 5
--fps 60`: five frames, no zoom on top of the base scale, about 83ms. The scale is the drawn *footprint* (a 0.94
frame of a 75-cell sprite covers 70 cells), not just the sampling density, and
the sprite's box is always placed at its settled size so her feet stay on one
row for the whole animation instead of sinking as she grows.

**Getting going.** The background is painted the moment it has been parsed
(~140ms), not when the first sprite frame is ready, and that is possible because
the renderer streams into a fifo while playback runs off the same stream: frame
1 is on screen at 140ms, frames 2..N follow on the clock, and the remaining
render happens behind the animation. Rendering everything first and then playing
it cost 400-500ms of black screen before anything moved.

Speed has two separate knobs: `--speed` multiplies playback (`--speed 2` halves
the time), and `--duration` says how long the whole appear should take whatever
the frame count is (`--duration 0.15 -n 12`). Both only change *when* frames are
shown, never how many are drawn -- the frames are rendered up front into a
staging file and then shown on an absolute clock, so a short snappy appear can
use 60fps+ without the renderer falling behind. Measured: 10 frames at 60fps
lands at 151ms against a 167ms budget, `--speed 2` at 76ms against 83ms.

`--bg` composites her over a background `.ans`. The black box the sprite art is
drawn on then stands in for the alpha channel of DDLC's pngs, so it can be
transparent (`--key`, black by default). 76% of the test sprite's cells are
plain black -- it is a full rectangle of it, like a png with a black background
-- and 2236 of those 2244 cells touch the edge of the art, so they are safe to
drop. The other 8 sit *inside* her silhouette (gaps between hair strands, eye
detail). So keying is a flood fill from the border rather than a blunt "delete
every black cell": `--key-flood` (the default over a background) keeps interior
dark pixels, `--key-all` is the blunt chroma key, `--key none` keeps the box.

Transparent cells are skipped with a cursor move, never painted: a printed
`" "` still carries the active SGR sequence, and would smear the sprite's last
colour (the box's black) across the stage -- the classic "why is there a black
rectangle" terminal bug.

The box does not have to be in the art at all -- it is only ever the fallback,
and `--no-clear` keys it away too, so a scene can draw its own backdrop and the
sprite just composites on top of it.

Implementation is `scripts/appear.sh` (argument handling, timing, cursor
hygiene) plus `scripts/lib/appear.awk` (parses the `.ans` into a cell grid, then
renders each frame). Parsing once and rendering per frame keeps a frame around
12ms, so even a loaded machine holds 30fps.

## Sprite / background format

Plain `.ans`: lines of characters with `ESC[38;2;R;G;Bm` truecolor sequences
(`38;5` and the usual `39` / `49` / `1` / `2` / `3` resets are understood too).
One character cell is one terminal cell. Background colours (`48;2`) are
supported for backgrounds; a plain glyph drawn in a foreground colour works
just as well and is what the existing sprite uses.

## Layout

```
scripts/appear.sh        the animation script
scripts/lib/appear.awk   .ans parser + frame renderer
sprites/<girl>/act-<n>/  character art
```

## Roadmap

- [x] appearing animation: fade in + slight grow, optional background
- [x] a scene script/format: backgrounds, sprite slots, dialogue
- [x] typewriter dialogue, DDLC-style quoting, ??? names and offstage voices
- [x] act 1 scene 1 in the real script (art still landing: residential bg, Sayori poses)
- [ ] choices
- [ ] more sprite slots (left / centre / right), plus the "not her turn" dimming
- [ ] act 1 content, the poem minigame, and the rest
