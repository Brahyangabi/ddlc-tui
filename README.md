# ddlc-tui

DDLC (Doki Doki Literature Club) recreated as a terminal program: the girls and
the backgrounds are truecolor `.ans` art, rendered cell by cell.

## Status

Concept stage. So far there is one sprite (`sprites/natsuki/act-1/Turnedaway3.ans`)
and the script that animates her entrance.

```sh
./scripts/appear.sh                     # natsuki fades in and grows a little
./scripts/appear.sh --bg bgs/club.ans   # ...in front of a background
./scripts/appear.sh --static > shot.ans # just the settled frame, for piping
./scripts/appear.sh --help              # every knob
```

Requirements: a truecolor (24-bit) terminal, `bash` 4+, `awk`, `tput`.
No Python, no dependencies to install.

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
bigger" rather than a zoom effect.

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
- [ ] a scene script/format: backgrounds, sprite slots, dialogue, choices
- [ ] more sprite slots (left / centre / right), plus the "not her turn" dimming
- [ ] act 1 content, the poem minigame, and the rest
