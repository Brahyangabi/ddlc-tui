#!/usr/bin/env bash
set -uo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export DDLC_ROOT=$root DDLC_FS_DIR=$tmp/fs
. "$root/scripts/lib/music.sh"
. "$root/scripts/lib/prompt.sh"
. "$root/scripts/lib/settings.sh"
COLS=80 ROWS=24
# Slider glyphs must stay intact even when Bash runs in the C locale. Verify
# exact 0%, 50%, 100% bars and the narrow-panel clipping path.
SET_TEXT=0 SET_MUSIC=50 SET_SOUND=100
LC_ALL=C _settings_paint > "$tmp/glyphs"
python3 - "$tmp/glyphs" <<'PY'
import sys
panel = open(sys.argv[1], encoding='utf-8').read()
assert '[' + '─'*20 + ']   0%' in panel
assert '[' + '█'*10 + '─'*10 + ']  50%' in panel
assert '[' + '█'*20 + '] 100%' in panel
assert '#' not in panel
PY
COLS=30 LC_ALL=C _settings_paint > "$tmp/narrow"
python3 - "$tmp/narrow" <<'PY'
import sys
open(sys.argv[1], encoding='utf-8').read()
PY
SET_TEXT=10 SET_MUSIC=100 SET_SOUND=100
# Initial right/left cannot adjust anything, and up/down cannot leave a slider
# while editing. Both Enter and Space can activate/deactivate a slider.
keys=(right space left down enter down space left space down space left space down space escape)
pos=0
_prompt_key() { REPLY=${keys[pos]}; pos=$((pos + 1)); }
_music_send() { printf '%s\n' "$1" >> "$tmp/commands"; }
music_sfx() { :; }
music_sfx_quit() { printf 'stopped\n' >> "$tmp/cues"; }
_settings_open > "$tmp/panel"
[[ $SET_TEXT == 5 && $TYPE_MS == 15 && $SET_MUSIC == 95 && $SET_SOUND == 95 && $SET_MUTE == 1 ]] || { echo "FAIL: settings interaction $SET_TEXT $TYPE_MS $SET_MUSIC $SET_SOUND $SET_MUTE"; exit 1; }
grep -q '"volume",95' "$tmp/commands" && grep -q '"volume",0' "$tmp/commands" && grep -q stopped "$tmp/cues" || { echo 'FAIL: live music/mute'; exit 1; }
grep -q 'Mute All' "$tmp/panel" && grep -q 'Music Volume' "$tmp/panel" && grep -q '\[X\]' "$tmp/panel" || { echo 'FAIL: popup contents'; exit 1; }
SET_TEXT=0 SET_MUSIC=0 SET_SOUND=0 SET_MUTE=0 TYPE_MS=0
_settings_load
[[ $SET_TEXT == 5 && $SET_MUSIC == 95 && $SET_SOUND == 95 && $SET_MUTE == 1 && $TYPE_MS == 15 ]] || { echo 'FAIL: saved settings'; exit 1; }
# Old installations saved the untouched 88% default. Migrate it once without
# changing an explicitly selected 88% on the new scale.
printf 'text=88\nmusic=55\n' > "$DDLC_FS_DIR/game/settings"
_settings_load
[[ $SET_TEXT == 10 && $TYPE_MS == 10 && $SET_MUSIC == 55 ]] || { echo 'FAIL: old default migration'; exit 1; }
printf 'version=1\ntext=88\n' > "$DDLC_FS_DIR/game/settings"
_settings_load
[[ $SET_TEXT == 88 && $TYPE_MS == 2 ]] || { echo 'FAIL: new-scale 88 percent'; exit 1; }
# Settings are data, never sourced as shell. Invalid values leave defaults alone.
printf 'text=999\nmute=2\nmusic=$(touch %s/pwned)\n' "$tmp" > "$DDLC_FS_DIR/game/settings"
SET_TEXT=10 SET_MUSIC=100 SET_MUTE=0
_settings_load
[[ $SET_TEXT == 10 && $SET_MUSIC == 100 && $SET_MUTE == 0 && ! -e $tmp/pwned ]] || { echo 'FAIL: invalid data'; exit 1; }
# Verify the actual cue player gets the chosen volume and mute suppresses cues.
mkdir -p "$tmp/bin" "$tmp/sfx"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$SFX_LOG"\n' > "$tmp/bin/mpv"
chmod +x "$tmp/bin/mpv"
: > "$tmp/sfx/select1.ogg"
export SFX_LOG="$tmp/sfx.log"
(
    . "$root/scripts/lib/music.sh"
    SND_DIR=$tmp/sfx SND_MPV=$tmp/bin/mpv SND_MPV_CHECKED=1
    SET_SOUND=35 SET_MUTE=0
    music_sfx select1
    wait
    SET_MUTE=1
    music_sfx select1
    wait
)
[[ $(wc -l < "$SFX_LOG") == 1 ]] && grep -q -- '--volume=35' "$SFX_LOG" || { echo 'FAIL: sound volume or mute'; exit 1; }
echo 'Settings interaction, live audio, persistence and validation passed'
