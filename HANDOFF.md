# Session Handoff — `Brahyangabi/ddlc-tui`

Branch: `arena/3a04a184-ddlc-tui` (latest commit: `270e411`, pushed to `origin`).

## What We Are Doing
- Writing and testing **Act 1, Scene 2** (`scripts/scenes/second-scene-act1.txt`), currently scripted up to Monika's entrance (`text Monika smiles sweetly.`).
- User is adding custom-mounted Natsuki sprites (e.g. `960×960` canvas, character flush to bottom, ~18.5% headroom at top, centered horizontally) and testing the scene live as they go.

## Recent Changes Completed on This Branch
1. **Re-cast pose preservation (`e6916d3`)**: `v_cast` in `scripts/scene.sh` keeps a character's existing `A_VAR[$name]` when she is already on stage (`T_ALPHA != 0` or `HIDDEN` set) unless a pending pose overrides it.
2. **Multi-character spacing (`0b5af5d`)**: `ddlc_pack` in `scripts/scene.sh` spreads `n > 1` characters evenly across `0 .. (COLS - 1 - want[n-1])` when their combined widths exceed `COLS - 1` (and uses `gap=4` when they fit), keeping `n == 1` centered.
3. **Slanted text (`63d42ac`)**: Added `D_SLANT` and `v_slanted` (`slanted ...` or `slanted text ...`) in `scripts/scene.sh`, rendering dialogue wrapped in ANSI italic (`\e[3m` ... `\e[23m`).
4. **Motion on bare `pose` lines (`62b7761`)**: `_run_line` now accepts `<char> pose <art> [jump|jumps|hop]` without a colon (e.g. `monika pose 3aa jumps`).
5. **Fade-out on `hide` (`270e411`)**: `v_hide` now calls `snapshot_start`, sets `T_ALPHA[$who]=0` and `HIDDEN[$who]=1` (preserving her spot/pose for layout), and runs `tween 220` so hidden characters fade out smoothly. `hide yuri natsuki` fades both out simultaneously.

## Key Conventions & Gotchas
- **Sprites**: User commits new `.ans` sprites to `main`; pull them with `git fetch && git checkout origin/main -- sprites/...` rather than building workarounds for missing art.
- **Display-name aliases**: `Girl 1<yuri> pose yuri2: ...` shows `"Girl 1"` on the plate while tracking `yuri` for pose, scale, and saves.
- **No `animate` command**: ImageMagick's `/usr/bin/animate` is on PATH; the script's animation function is `tween`.
- **Syntax check**: Always run `bash -n scripts/scene.sh` after editing `scripts/scene.sh`.
