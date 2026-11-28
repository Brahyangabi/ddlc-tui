#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# stage.sh -- the layout rules: where a character stands.
#
# A scene says *who* is on screen; this decides *where*.  Positions are the
# fraction of the terminal across which the sprite's left edge sits, so they
# hold at any width.  With N characters on screen they are spread over the
# middle of the screen the way DDLC spreads them: one is centred, two sit left
# and right of centre, three left/centre/right, four evenly.
#
# Slots 1..4 are *declared* positions, not ranks: a scene can put characters in
# 2 and 3 and leave 1 empty (a pair standing right of centre), which is how
# DDLC sets up "she is already off to the side" before someone fades in.
#
# Safe to source more than once.
# ---------------------------------------------------------------------------
[[ -n ${_DDLC_STAGE_SOURCED:-} ]] && return 0
_DDLC_STAGE_SOURCED=1

# Default slot positions.  Configurable: `slots 0.18 0.40 0.60 0.82` in a scene
# header overrides them for that scene, which is the hook for art that is not
# drawn to the same aspect as DDLC's.
_DDLC_SLOT_DEFAULT=(0.14 0.38 0.62 0.86)
_DDLC_SLOT=("${_DDLC_SLOT_DEFAULT[@]}")

# Named positions beyond the four slots, so a cutscene can say something the
# slot model does not cover without inventing coordinates in the scene file.
ddlc_named_position() {
    case $1 in
        farleft)  printf '0.00\n' ;;
        left)     printf '0.14\n' ;;
        midleft)  printf '0.33\n' ;;
        center)   printf '0.50\n' ;;
        midright) printf '0.67\n' ;;
        right)    printf '0.86\n' ;;
        farright) printf '1.00\n' ;;
        *) return 1 ;;
    esac
}

# Off-screen anchors for enter/exit and intrude: the sprite is parked this far
# past the edge, measured in sprite widths, so it is fully out of frame
# whatever size it is.
ddlc_offpos() {
    case $1 in
        left)  printf '%s\n' "$(awk -v w="${2:-0}" 'BEGIN{printf "%.6f", -(w + 1) / (w > 0 ? w : 1) * 0.3}')" ;;
        right) printf '%s\n' "$(awk -v w="${2:-0}" 'BEGIN{printf "%.6f", 1 + (w + 1) / (w > 0 ? w : 1) * 0.3}')" ;;
        *) return 1 ;;
    esac
}
