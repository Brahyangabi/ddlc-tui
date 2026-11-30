# render.awk -- draw one stage of a scene: a background plus any number of
# sprites, each at its own position, scale and alpha.
#
# This is the frame composer.  Unlike appear.awk (one sprite, one animation,
# a script and a pacer) it knows nothing about time: it is handed a *state* and
# draws it.  The scene runtime asks for a state per frame; an appear animation
# is just a state whose alpha and scale move.
#
# Input: one plan file (see PLAN), then one .ans per layer.
#
#   plan lines, in draw order:
#     bg <file>                          the background layer
#     sp <file> <slot> <x> <y> <scale> <alpha>
#
#   x, y are terminal cells for the top-left of the sprite; alpha 0..1 dims
#   every colour, which is the fade.
#
# Invoked by scripts/lib/scene.sh -- run a scene, not this.

function glen(s,   c) {
    if (s == "") return 1
    c = substr(s, 1, 1)
    if (c <= B1) return 1
    if (c <= B2) return 2
    if (c <= B3) return 3
    return 4
}

function colour(r, g, b, kind,   key, id) {
    key = kind ":" r ";" g ";" b
    if (key in CID) return CID[key]
    id = ++NPAL
    CID[key] = id
    PR[id] = r; PG[id] = g; PB[id] = b
    return id
}

function x256(idx, kind,   r, g, b) {
    if (idx < 16) {
        r = (idx == 1 || idx == 9 || idx == 5 || idx == 13) ? 255 : 0
        g = (idx == 2 || idx == 10 || idx == 6 || idx == 14) ? 255 : 0
        b = (idx == 4 || idx == 12 || idx == 5 || idx == 6 || idx == 13 || idx == 14) ? 255 : 0
        if (idx == 9 || idx == 10 || idx == 11) { r = 128; g = 128; b = 128 }
        if (idx == 12) { r = 192; g = 192; b = 192 }
        return colour(r, g, b, kind)
    }
    if (idx < 232) {
        idx -= 16
        r = int(idx / 36); g = int((idx % 36) / 6); b = idx % 6
        return colour(r * 51, g * 51, b * 51, kind)
    }
    idx = (idx - 232) * 10 + 8
    return colour(idx, idx, idx, kind)
}

# one SGR for a palette slot, scaled by this layer's alpha
function sagr(kind, id, alpha,   r, g, b, key) {
    if (!id) return ""
    key = kind ":" id ":" alpha
    if (key in ASD) return ASD[key]
    r = int(PR[id] * alpha + 0.5)
    g = int(PG[id] * alpha + 0.5)
    b = int(PB[id] * alpha + 0.5)
    ASD[key] = ESC "[" (kind == "f" ? 38 : 48) ";2;" r ";" g ";" b "m"
    return ASD[key]
}

# sagr() assumes the cell really needs a new escape.  These art files are
# dithered, and that dither *is* the shading: quantising the colours to merge
# escapes turns a mesh of near-identical cells into visible solid blocks, which
# is worse than the bytes it saves (about 13 ms a frame here, at 100x44).
# The escape runs are found instead by the per-cell comparison below, which is
# exact and costs nothing in fidelity.
function at(row, col) {
    if (row < 1) row = 1
    if (col < 1) col = 1
    return ESC "[" row ";" col "H"
}

# Parse one .ans line into grid p.  A cell keeps its glyph and the fg/bg palette
# slots in force there, so backgrounds drawn with colour-as-background work
# exactly like ones drawn with colour-as-foreground glyphs.
function parse(text, p,   n, k, s, h, q, m, i, L, cnt, y, x, g) {
    y = FNR
    x = 0
    n = split(text, seg, ESC)
    for (k = 2; k <= n; k++) {
        s = seg[k]
        h = index(s, "m")
        if (h == 0) continue
        prm = substr(s, 1, h - 1)
        glyphs = substr(s, h + 1)

        if (substr(prm, 1, 5) == "[38;2") {
            m = split(substr(prm, 7), q, ";")
            if (m >= 3) PFG[p] = colour(q[1] + 0, q[2] + 0, q[3] + 0, "f")
        } else if (substr(prm, 1, 5) == "[48;2") {
            m = split(substr(prm, 7), q, ";")
            if (m >= 3) PBG[p] = colour(q[1] + 0, q[2] + 0, q[3] + 0, "b")
        } else if (substr(prm, 1, 5) == "[38;5") {
            m = split(substr(prm, 6), q, ";")
            if (m >= 1) PFG[p] = x256(q[1] + 0, "f")
        } else if (substr(prm, 1, 5) == "[48;5") {
            m = split(substr(prm, 6), q, ";")
            if (m >= 1) PBG[p] = x256(q[1] + 0, "b")
        } else if (prm == "[39") {
            PFG[p] = 0
        } else if (prm == "[49") {
            PBG[p] = 0
        } else if (prm == "[0" || prm == "[") {
            PFG[p] = 0; PBG[p] = 0
        }

        if (glyphs == "") continue
        L = glen(glyphs)
        cnt = length(glyphs) / L
        for (i = 0; i < cnt; i++) {
            x++
            g = substr(glyphs, i * L + 1, L)
            GL[y, x, p] = g
            GF[y, x, p] = PFG[p]
            GB[y, x, p] = PBG[p]
        }
    }
    if (x > W[p]) W[p] = x
    if (y > H[p]) H[p] = y
}

# Should this cell of f be painted at all?  A sprite's transparent area is not
# always absent from the grid: these files are keyed by colour, so a hole is a
# cell that *has* a glyph -- usually a space -- painted in the key colour.  Only
# checking for a missing grid entry paints the whole rectangle around her.
function isdrawable(sy, sx, f) {
    if (!((sy, sx, f) in GL)) return 0
    if (iskey(sy, sx, f)) return 0
    return 1
}

# Is this palette slot the key colour?  0 means "no colour set", and these
# sprites also carry an explicit 38;2;0;0;0, so both count as black.
function iskeycol(id,   r, g, b) {
    if (id == 0) return (KEYR == 0 && KEYG == 0 && KEYB == 0)
    r = PR[id]; g = PG[id]; b = PB[id]
    if (r != KEYR || g != KEYG || b != KEYB) return 0
    return 1
}

# Is this cell of file f the key colour?  (KEYFLOOD: only the region touching
# the edge, which leaves the real black pixels inside her hair alone.)
function iskey(sy, sx, f,   d, ny, nx) {
    if (!HASKEY) return 0
    if (!((sy, sx, f) in GL)) return 1
    if (!iskeycol(GF[sy, sx, f]) || !iskeycol(GB[sy, sx, f])) return 0
    if (!KEYFLOOD) return 1
    flood(f)
    return ((sy, sx, f) in KT)
}

function flood(f,   y, x, nq, head, d, ny, nx) {
    if (f in FLOODED) return
    FLOODED[f] = 1
    h = H[f]; w = W[f]
    nq = 0
    for (y = 1; y <= h; y++)
        for (x = 1; x <= w; x++) {
            if (!((y, x, f) in GL)) continue
            if (!iskeycol(GF[y, x, f]) || !iskeycol(GB[y, x, f])) continue
            if (y == 1 || y == h || x == 1 || x == w) {
                KT[y, x, f] = 1
                QY[++nq] = y; QX[nq] = x
            }
        }
    for (head = 1; head <= nq; head++) {
        y = QY[head]; x = QX[head]
        for (d = 0; d < 4; d++) {
            ny = y + DY[d]; nx = x + DX[d]
            if (ny < 1 || ny > h || nx < 1 || nx > w) continue
            if ((ny, nx, f) in KT) continue
            if (!((ny, nx, f) in GL)) continue
            if (!iskeycol(GF[ny, nx, f]) || !iskeycol(GB[ny, nx, f])) continue
            KT[ny, nx, f] = 1
            QY[++nq] = ny; QX[nq] = nx
        }
    }
}

BEGIN {
    ESC = sprintf("%c", 27)
    B1 = sprintf("%c", 127)
    B2 = sprintf("%c", 223)
    B3 = sprintf("%c", 239)
    TCOLS = TCOLS + 0
    TROWS = TROWS + 0
    HASKEY = HASKEY + 0
    NOBG = NOBG + 0
    KEYFLOOD = KEYFLOOD + 0
    KEYR = KEYR + 0; KEYG = KEYG + 0; KEYB = KEYB + 0
    DY[0] = -1; DX[0] = 0; DY[1] = 1; DX[1] = 0
    DY[2] = 0; DX[2] = -1; DY[3] = 0; DX[3] = 1
    NPAL = 0
    PFG[0] = 0; PBG[0] = 0
    W[0] = 0; H[0] = 0
    NL = 0
}

# ---- the plan -------------------------------------------------------------
FILENAME == PLAN {
    if ($1 == "bg") {
        NL++; LKIND[NL] = "bg"; LFILE[NL] = $2 + 0
        # optional 4th column: 0..1 mix for a background cross-fade.  No column
        # means 1 -- a plain background, painted as it always was.
        LBGA[NL] = ($4 == "") ? 1 : $4 + 0
    }
    if ($1 == "sp") {
        NL++
        LKIND[NL] = "sp"
        LFILE[NL] = $2 + 0
        LX[NL] = $4 + 0
        LY[NL] = $5 + 0
        LSCALE[NL] = $6 + 0
        LALPHA[NL] = $7 + 0
    }
    next
}

# ---- the art: one grid per input file -------------------------------------
FNR == 1 { FI++ }
{ parse($0, FI) }


# ---- colour, for a background cross-fade -----------------------------------
# Palette entries are ids, so mixing means looking both ids up in the palette and
# packing the blend into the same table.  Only ever called while a background is
# fading, so it costs nothing on the normal path.
function mixblack(a, t,   r, g, bl) {
    r  = int(PR[a] * t + 0.5)
    g  = int(PG[a] * t + 0.5)
    bl = int(PB[a] * t + 0.5)
    return colour(r, g, bl, "f")
}

function mixid(a, b, t,   r, g, bl) {
    if (!a) a = b
    if (!b) b = a
    r  = int(PR[a] + (PR[b] - PR[a]) * t + 0.5)
    g  = int(PG[a] + (PG[b] - PG[a]) * t + 0.5)
    bl = int(PB[a] + (PB[b] - PB[a]) * t + 0.5)
    return colour(r, g, bl, "f")
}

# Blend the two cutscene cells over black, independently for foreground and
# background. Missing cells fade to/from black; an unspecified foreground in a
# present cell uses the terminal's usual white, while its background is black.
function xcomponent(id, channel, present, foreground) {
    if (!present) return 0
    if (!id) return foreground ? 255 : 0
    if (channel == 1) return PR[id]
    if (channel == 2) return PG[id]
    return PB[id]
}
function xcolor(a, b, old_present, new_present, foreground, t,   r,g,bl) {
    r = int(xcomponent(a,1,old_present,foreground) * (1-t) + xcomponent(b,1,new_present,foreground) * t + 0.5)
    g = int(xcomponent(a,2,old_present,foreground) * (1-t) + xcomponent(b,2,new_present,foreground) * t + 0.5)
    bl = int(xcomponent(a,3,old_present,foreground) * (1-t) + xcomponent(b,3,new_present,foreground) * t + 0.5)
    return colour(r,g,bl,foreground ? "f" : "b")
}

END {
    RSCH = sprintf("%c", 30)
    if (CUTSCENE_BLEND) {
        # A terminal cell can show only one glyph: keep the old glyph in the
        # first half and the new one in the second, blending their colors for
        # the entire transition. Cells present in just one image fade to black.
        t = CUTSCENE_BLEND + 0
        h = H[1] > H[2] ? H[1] : H[2]
        w = W[1] > W[2] ? W[1] : W[2]
        for (y=1; y<=h && (TROWS<=0 || y<=TROWS); y++) {
            out = at(y,1); cf = cb = -1
            wx = w
            if (TCOLS > 0 && wx >= TCOLS) wx = TCOLS-1
            if (y == TROWS && TCOLS > 0 && wx > TCOLS-2) wx = TCOLS-2
            for (x=1; x<=wx; x++) {
                op = ((y,x,1) in GL); np = ((y,x,2) in GL)
                if (!op && !np) { out = out ESC "[0m "; cf = cb = -1; continue }
                g = (t < 0.5 && op) || !np ? GL[y,x,1] : GL[y,x,2]
                fq = xcolor(GF[y,x,1], GF[y,x,2], op, np, 1, t)
                bq = xcolor(GB[y,x,1], GB[y,x,2], op, np, 0, t)
                if (fq != cf) { out = out sagr("f",fq,1); cf=fq }
                if (bq != cb) { out = out sagr("b",bq,1); cb=bq }
                out = out (g == "" ? " " : g)
            }
            printf "%s\n", out ESC "[0m"
        }
        printf "%s\n", RSCH
        fflush()
        exit
    }
    for (L = 1; L <= NL; L++) {
        f = LFILE[L]
        if (W[f] == 0 || H[f] == 0) continue
        h = H[f]; w = W[f]

        if (LKIND[L] == "bg" && !NOBG) {
            # A cross-fade is done by moving each cell's *colour*, not by drawing
            # a third image on top: the art is braille, so there is no alpha to
            # interpolate.  Mixing the foreground and the background colour
            # towards each other sends a cell to the middle of the palette
            # first (darkening, as if the lights went out) and then forward into
            # the new art's colours.  Cells that have faded most of the way are
            # skipped, so the new background is painting itself in.
            bg_a = (L in LBGA) ? LBGA[L] : 1
            if (bg_a < 0.06) continue
            for (y = 1; y <= h; y++) {
                if (TROWS > 0 && y > TROWS) break
                out = at(y, 1)
                cf = 0; cb = 0
                # never paint the bottom-right cell of the screen: a terminal
                # leaves the cursor "pending" after it, and the next row's
                # cursor move then wraps and scrolls the whole frame
                wx = w
                if (TCOLS > 0 && wx >= TCOLS) wx = TCOLS - 1
                if (y == TROWS && TCOLS > 0 && wx > TCOLS - 2) wx = TCOLS - 2
                for (x = 1; x <= wx; x++) {
                    if (TCOLS > 0 && x >= TCOLS) break
                    if (!((y, x, f) in GL)) { out = out " "; continue }
                    g = GL[y, x, f]
                    fq = GF[y, x, f]; bq = GB[y, x, f]
                    if (bg_a < 0.999) {
                        # Background art carries its colour on both the glyph
                        # and the cell behind it, so mixing it against the cell
                        # is a no-op.  The way a background fades is towards
                        # black: at bg_a 0 the room is gone, at 1 it is itself.
                        fq = mixblack(fq, bg_a)
                        bq = fq
                    }
                    if (fq != cf) {
                        out = out sagr("f", fq, 1); cf = fq
                    }
                    if (bq != cb) {
                        out = out sagr("b", bq, 1); cb = bq
                    }
                    out = out ((g == "") ? " " : g)
                }
                # no reset here: forcing a clean slate every row means the next
                # row re-sends its first colour, and this art changes colour
                # every cell, so that is a whole extra escape per row for
                # nothing.  Layers that need one emit it themselves.
                printf "%s\n", out
            }
            continue
        }

        # ---- a sprite: nearest-neighbour at this scale, drawn from its own
        # top-left.  The caller does the anchoring: it knows which edge the
        # sprite is pinned to, so this only needs to know where to start.
        sc = LSCALE[L]; if (sc <= 0) sc = 1
        a = LALPHA[L]; if (a <= 0) continue
        DW = int(w * sc + 0.5); if (DW < 1) DW = 1
        DH = int(h * sc + 0.5); if (DH < 1) DH = 1

        cy = h; cx = (w + 1) / 2
        for (y = 1; y <= DH; y++) {
            sy = int(cy + (y * h / DH - cy) / sc + 0.5)
            if (sy < 1) sy = 1
            if (sy > h) sy = h
            SY[y] = sy
        }
        for (x = 1; x <= DW; x++) {
            sx = int(cx + (x * w / DW - cx) / sc + 0.5)
            if (sx < 1) sx = 1
            if (sx > w) sx = w
            SX[x] = sx
        }

        # Transparent cells are skipped with a cursor move, never painted: a
        # painted space carries the current SGR and would smear the stage.
        for (y = 1; y <= DH; y++) {
            ry = LY[L] + y - 1
            if (TROWS > 0 && ry > TROWS) break
            if (ry < 1) continue
            sy = SY[y]
            row = ""
            x = 1
            # as above: the last cell of the last row stays untouched
            rmax = (TCOLS > 0) ? TCOLS - 1 : DW
            if (TROWS > 0 && ry == TROWS) rmax = TCOLS - 2
            while (x <= DW) {
                rx = LX[L] + x - 1
                if (rx > rmax) break
                if (rx < 1 || !isdrawable(sy, SX[x], f)) { x++; continue }
                row = row at(ry, rx)
                cf = 0; cb = 0
                while (x <= DW) {
                    rx = LX[L] + x - 1
                    if (rx > rmax) break
                    if (rx < 1) { x++; continue }
                    sx = SX[x]
                    if (!isdrawable(sy, sx, f)) break
                    fq = GF[sy, sx, f]; bq = GB[sy, sx, f]
                    if (fq != cf) {
                        row = row sagr("f", fq, a); cf = fq
                    }
                    if (bq != cb) {
                        row = row sagr("b", bq, a); cb = bq
                    }
                    row = row ((GL[sy, sx, f] == "") ? " " : GL[sy, sx, f])
                    x++
                }
                row = row ESC "[0m"
            }
            if (row != "") printf "%s\n", row
        }
    }
    if (!NOBG) printf "%s\n", RSCH
    fflush()
}
