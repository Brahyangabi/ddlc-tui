# DDLC TUI

A work-in-progress terminal recreation of Doki Doki Literature Club, written in
Bash and awk. It uses truecolor `.ans` art for backgrounds and characters, a
scene-script runtime for dialogue and staging, and `mpv` for music and sound.

## Current status

This is **not a complete game**. New Game starts Act 1's opening, clubroom,
and walk-home scenes, followed by the first poem screen and the fourth scene.
The Natsuki fifth-scene route now reaches the poem-sharing choice. Its individual
poem-sharing scenes and the Sayori and Yuri fifth-scene routes have not been
added yet.

Implemented so far: startup screens and title menu, dialogue with a typewriter,
character poses and staging, music and sound effects, save/load, settings, and
the Act 1 poem minigame. Missing backgrounds or poses in a scene produce a
warning and let it continue; a missing pose leaves the character's current art
in place.

## Requirements

- Bash 4 or newer, awk, `tput`, and standard Unix utilities.
- A terminal with UTF-8, truecolor support and ANSI cursor control.
- **Recommended size: at least 197 columns × 55 rows** for the title art and
  notebook. The title screen warns before cropping on smaller terminals.
- `mpv` for music and sound; the game can run silently without it. Music control
  also needs a Unix-socket sender: Python 3, `socat`, or compatible `nc`.
- Python 3 is needed for some tests. ImageMagick is only needed for the
  separate outlined-text preview, not for the game.

On Debian/Ubuntu, for example, install audio with `sudo apt install mpv`.

## Start the game

From the repository root:

```sh
./scripts/title.sh
```

The Team Salvato screen holds for about 2.5 seconds, followed by the warning
screen for about 3 seconds; each transitions through black before the title
appears. The title music starts before the intro screens. The menu offers New
Game, Load Game, Settings, Help and Close.

- **Up/down** selects a title-menu item; **Space/Enter** activates it.
- New Game asks for a name on the first run. Names are up to 15 characters,
  using letters, digits and basic punctuation, without spaces. On later starts,
  the stored name is reused.
- The title supports `--player NAME` and `--cols`/`--rows` overrides. See
  `./scripts/title.sh --help`. `--no-wait` skips the intro and interactive menu
  for capture/testing.

### Dialogue controls

| Key | Action |
| --- | --- |
| Space / Enter | Finish typing the current line, then advance with another press |
| Arrow key | Open the dialogue's Save / Load / Settings button strip |
| Left / right | Move between buttons while the strip has focus |
| Space / Enter | Activate the focused button |
| Escape | Close the button strip; from dialogue, leave the scene |
| Q | Leave the scene from dialogue |
| S / L | Open Save / Load directly from dialogue |

Dialogue uses a borderless pink panel and a one-row white nameplate. Dialogue
text is white; the nameplate uses dark text. Inline `*asterisks*` in a scene
make the enclosed text italic. Regular terminal glyphs do **not** have colored
outlines.

### Settings

Settings is available from both the title and the dialogue button strip. Use
up/down to select a label in the left column. Press Space/Enter on a slider to
adjust it with left/right; press Space/Enter again to stop adjusting. Mute All
toggles directly. Escape exits slider adjustment first, then closes the panel.
The right column only displays values; it is not separately selectable.

Text Speed defaults to 10%; its fastest setting displays text instantly. Music
Volume and Sound Volume are separate, and Mute All silences both. Settings are
saved across runs in `filesystem/game/settings`.

### Saves and player files

There are 56 numbered save slots. The save picker refuses an occupied slot; the
load picker refuses an empty one. Save files record the scene, line, player
name, music and completed poem scores. Loading reconstructs the stage by
replaying the scene up to the saved line.

By default, player state lives in the ignored `filesystem/` working copy:

```text
filesystem/characters/          working .chr files
filesystem/game/firstrun         first-run marker
filesystem/game/playername       stored player name
filesystem/game/saves/           save-slot files
filesystem/game/settings         settings
filesystem/game/poem-act1.txt   latest completed poem result
filesystem/.master/characters/   pristine .chr copies used for restoration
```

Set `DDLC_FS_DIR` to put the working copy elsewhere. These files are player
data: deleting or resetting them affects your game. A new game clears the
previous poem result but does not delete saved slots. Scene file operations can
restore character files from the master copies; see the scene reference below.

## Poem minigame

The Act 1 poem screen is implemented and can be tried separately:

```sh
./scripts/scene.sh scripts/scenes/poemact1.txt
```

Choose 20 words. Each page has ten random words in two columns; use arrow keys
to move and Space/Enter to choose. The selected word is bold and underlined with
a pink outline. The notebook counter starts at `1/20`. Q and bare Escape do
not exit the poem screen.

Each word awards points to Sayori, Natsuki and Yuri. The girl receiving three
points reacts with her hop sticker; the stickers also move idly. The completed
poem's scores and winner are saved, survive scene changes, and are included in
save-slot snapshots. Ties resolve in the order Sayori, Natsuki, Yuri. Completing
another poem replaces the previous result.

In `--no-wait` or non-interactive capture mode, the poem screen draws once and
returns without recording a result. It is not yet connected to the unfinished
clubroom scene's ending.

## Running and writing scenes

```sh
./scripts/scene.sh scripts/scenes/first-scene-act1.txt
./scripts/scene.sh scripts/scenes/second-scene-act1.txt
./scripts/scene.sh --verbs
./scripts/scene.sh --no-wait scripts/scenes/second-scene-act1.txt > capture.ans
```

Scenes describe dialogue and staging rather than coordinates or frame counts.
For example:

```text
bg clubroom
playmusic 1.00
cast natsuki yuri
natsuki pose schoolb: What are you looking at?
yuri: Welcome to the club.
sayori pose ori17
intrude sayori left
sayori: Hello~!
sayori behind natsuki
stopintrude sayori
fadeoutmusic
```

`cast` lays characters out and animates changes. `intrude` slides a character
in and leaves her there until `stopintrude`; other visible characters shift away
and return afterwards, unless a new `cast` has replaced the layout. `behind`
intentionally overlaps two visible characters and draws the first behind the
second. `hide`/`unhide` affect visibility; `veil`/`unveil` affect the displayed
name. A pose can be set before a character appears or on the same line as
speech. To change several poses at once, use a line such as
`natsuki pose y18 monika pose mon7`; the scene redraws after both changes.
`next FILE` fades the scene to black and fades in the next scene. Changing
backgrounds crossfades between them. `cutscene NAME` clears the cast and
fades in `cutscenes/NAME/1.ans`; each `cutscene progress` crossfades to the
next numbered frame over about 0.25 seconds, plus rendering time. Dialogue
continues over the art. `cutscene end` fades back to the background from before
the cutscene, or to a `bg NAME` queued during it, with the cast cleared.
Consecutive `choice text: QUESTION` and `choice LABEL=_command_ _command_` lines make a menu;
Up enters the choices, and Space or Enter executes the selected commands in order.

Music tracks are addressed by number: `playmusic 1.02` resolves the corresponding
file in `music/`. `stopmusic` cuts immediately; `fadeoutmusic` fades to silence
and stops over 500 ms, or accepts a duration such as `fadeoutmusic 250`.
Use `playmusic 1.04 variant sayori` for a track in `music/variants/sayori/`.
`readpoem FILE` shows a poem from `scripts/lib/poems/` using the track named
on its first line, and restores the previous music afterward. Space or Enter
closes the page; Up/Down scrolls longer poems.
Write `continuemusic` before `next FILE` to keep the current track playing
through that scene transition without restarting it. Changing tracks fades out
the old one first. Moving a selection uses `select1.ogg`; confirmations use
`select2.ogg`.

`poem act1` opens the minigame, and `route GIRL FILE` can hand off to a scene
based on the latest completed poem. These commands are available for future
story scenes; their presence does not mean all routes are written.

See [the scene reference](scripts/scenes/README.md) and the output of
`./scripts/scene.sh --verbs` for more details. `--no-wait` is intended for
non-interactive playback or captures; it does not play through a poem's 20
selections.

### Useful overrides

- `DDLC_FS_DIR=/path` changes where player state is stored.
- `DDLC_ROOT=/path` changes where the scripts look for art and audio assets.
- `DDLC_TYPE_MS=0` disables the typewriter initially; changing Text Speed in
  Settings applies the slider's value.
- `DDLC_MUSIC_FADE=MS` changes the fade used when replacing a music track.
- `--cols N --rows N` on the title or scene runner override terminal dimensions.

## Art and development tools

Character poses live in `sprites/<character>/<pose>.ans`; backgrounds are in
`bgs/`, intro/title art in `startscreens/`, and poem stickers in
`sprites/poems/`. The renderer uses ANSI colors and character cells, measuring
sprite ink for layout and keying the surrounding black background for
transparency.

```sh
./scripts/appear.sh --list
./scripts/appear.sh sayori
./scripts/appear.sh natsuki --bg bgs/clubroom.ans
./scripts/appear.sh --help
```

`scripts/outline-preview.sh` is an **unintegrated experiment**, not the game's
current text renderer. It requires ImageMagick `convert`, DejaVu Sans Bold and
an 80-column truecolor terminal; its oversized pixel-text output is not used in
gameplay.

## Tests

From the repository root, shell tests can be run with Bash and Python tests with
Python 3, for example:

```sh
bash scripts/tests/dialogue-test.sh
python3 scripts/tests/dialogue-border-test.py
bash scripts/tests/poem-test.sh
python3 scripts/tests/poem-hop-test.py
bash scripts/tests/music-test.sh
bash scripts/tests/intrude-room-test.sh
python3 scripts/tests/intrude-room-replay-test.py
```

Additional tests for settings, saves/files, title intro, text speed, staging and
popups live in `scripts/tests/`. Audio tests use a stand-in for `mpv`; they
check commands and state, not whether your speakers produce sound. Tests use
temporary player directories rather than your normal saves.
