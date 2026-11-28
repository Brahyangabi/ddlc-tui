# appear.awk -- render a DDLC-style "character appears" animation from a
# truecolor .ans sprite (optionally over a .ans background).
#
# Both files are parsed into a cell grid (one cell = one glyph + one foreground
# and one background colour).  Each frame is then produced from the sprite grid
# by
#
#   1. resampling it around its anchor with the frame's scale  -> the sprite
#      grows in place ("slightly bigger"),
#   2. multiplying the sprite's palette by the frame's alpha   -> the sprite
#      fades up out of the dark.
#
# An easing curve drives both, and the palette is not quantised: at the settled
# frame every colour in the art comes out exactly as it went in.
#
# Invoked by scripts/appear.sh -- run that, not this.
#
# Inputs (-v):
#   FRAME0, FRAME_LAST   frames to emit, 1-based
#   FRAMES               total frames in the animation (for the curve)
#   SCALE0, SCALE1       scale of the first frame / once settled
#   GAMMA                fade curve exponent (<1 lifts the shadows)
#   OFFX, OFFY           sprite position; 0 = centred / standing on the floor
#   TCOLS, TROWS         terminal size
#   HAS_BG, BG           whether the first input file is a background, and
#                        its path (only used for the error message)
#   HASKEY, KEYR/KEYG/KEYB, KEYFLOOD
#                        treat cells of that colour as transparent, so a sprite
#                        drawn on a black box composites onto a background like
#                        a DDLC png with an alpha channel.  KEYFLOOD=1 only
#                        keys the key-coloured region *connected to the edge*
#                        (magic wand), which leaves dark pixels inside the art
#                        alone -- these sprites have real black cells in the
#                        gaps of her hair
#   PAINT_STAGE          1 = paint the background/backdrop layer
#   PAINT_FIRST          1 = and attach it to frame 1 (only the run that owns
#                        the animation's first frame should set this)
#   STATIC               1 = emit everything in one go (no pacing here at all)
#   SEP                  1 = terminate each frame with a record separator, so a
#                        single run can stream every frame to a pacer
# Output: raw ANSI frames on stdout.

function glen(s,   c) {
    # byte length of the utf-8 glyph that starts s
    if (s == "") return 1
    c = substr(s, 1, 1)
    if (c <= B1) return 1
    if (c <= B2) return 2
    if (c <= B3) return 3
    return 4
}

function colour(r, g, b, kind,   key, id) {
    # rgb -> palette slot; kind is "f" or "b" only to keep the two separate
    key = kind ":" r ";" g ";" b
    if (key in CID) return CID[key]
    id = ++NPAL
    CID[key] = id
    PR[id] = r; PG[id] = g; PB[id] = b
    return id
}

function x256(idx, kind) {
    # 256-colour palette -> deduped rgb (our parser keeps truecolor exact)
    if (idx < 16) {
        r = (idx % 2) * 128; g = (int(idx / 2) % 2) * 128; b = (int(idx / 4) % 2) * 128
    } else if (idx < 232) {
        idx -= 16
        r = 55 + (int(idx / 36) % 6) * 40
        g = 55 + (int(idx / 6) % 6) * 40
        b = 55 + (idx % 6) * 40
    } else {
        r = g = b = 8 + (idx - 232) * 10
    }
    return colour(r, g, b, kind)
}

function sagr(kind, id,   r, g, b, key) {
    # cached SGR sequence for a palette slot
    key = kind id SC
    if (key in SGC) return SGC[key]
    r = PR[id]; g = PG[id]; b = PB[id]
    if (kind == "f") SGC[key] = ESC "[38;2;" r ";" g ";" b "m"
    else             SGC[key] = ESC "[48;2;" r ";" g ";" b "m"
    return SGC[key]
}

function iskey(y, x, p,   f, b) {
    f = GF[y, x, p]; b = GB[y, x, p]
    if (f && PR[f] == KEYR && PG[f] == KEYG && PB[f] == KEYB) return 1
    if (b && PR[b] == KEYR && PG[b] == KEYG && PB[b] == KEYB) return 1
    return 0
}

function opaque(sy, sx) {
    if (sy < 1 || sy > h || sx < 1 || sx > w) return 0
    if (!((sy, sx, 0) in GL)) return 0
    if (GL[sy, sx, 0] == " ") return 0
    if (HASKEY && ((sy, sx) in KEYT)) return 0
    return 1
}

# Emit whatever SGR changes a cell needs, and report the state it leaves in
# SGRC[1..3] (fg, bg, attr) so the caller can carry it to the next cell.
function cellSGR(sy, sx, cf, cb, ca,   o, f, b, a) {
    o = ""
    f = GF[sy, sx, 0]; b = GB[sy, sx, 0]; a = GA[sy, sx, 0]
    if (a != ca) {
        o = o ESC "[0m" (a ? ESC "[" a "m" : "")
        cf = -2; cb = -2
    }
    if (f != cf) {
        o = o ((f == 0) ? ESC "[39m" : DIMF[f])
        cf = f
    }
    if (b != cb) {
        # sprite backgrounds are not faded: the stage under her is not dimmed
        o = o ((b == 0) ? ESC "[49m" : sagr("b", b))
        cb = b
    }
    SGRC[1] = cf; SGRC[2] = cb; SGRC[3] = a
    return o
}


# Build the stage (background .ans, or the black backdrop) as one block of
# output.  All state is local: this must not touch y/x/out/cf/cb/ca of the
# caller.
function buildstage(   y, x, g, out, cf, cb, ca, pad, ymax) {
    STAGECNT = 0
    if (HAS_BG) {
        for (y = 1; y <= H[1]; y++) {
            if (TROWS > 0 && y > TROWS) break      # never write past the
            out = at(y, 1)                        # bottom: it would scroll
            cf = 0; cb = 0; ca = 0
            for (x = 1; x <= W[1]; x++) {
                if (TCOLS > 0 && x > TCOLS) break  # nor past the right edge
                if (!((y, x, 1) in GL)) { out = out " "; continue }
                g = GL[y, x, 1]
                if (GF[y, x, 1] != cf) {
                    out = out (GF[y, x, 1] ? sagr("f", GF[y, x, 1]) : ESC "[39m")
                    cf = GF[y, x, 1]
                }
                if (GB[y, x, 1] != cb) {
                    out = out (GB[y, x, 1] ? sagr("b", GB[y, x, 1]) : ESC "[49m")
                    cb = GB[y, x, 1]
                }
                if (GA[y, x, 1] != ca) {
                    ca = GA[y, x, 1]
                    out = out ESC "[0m" (ca ? ESC "[" ca "m" : "")
                    cf = -2; cb = -2
                    out = out (cf != 0 ? "" : "")
                    cb = -2
                }
                out = out ((g == "") ? " " : g)
            }
            STAGEROW[++STAGECNT] = out ESC "[0m"
        }
    } else if (!HASKEY) {
        # no background and no keying: give the sprite a black box to stand in,
        # which is how these sprites are drawn anyway.  Size it to the settled
        # footprint, not to the art: at --scale 0.6 an art-sized box would be
        # half again wider than she is and the "background" would give the zoom
        # away as a black slab around her.
        pad = SW + 2
        if (TCOLS > 0 && OFFX + pad - 1 > TCOLS) pad = TCOLS - OFFX + 1
        if (pad < 1) pad = 1
        ymax = SH + 1
        if (TROWS > 0 && OFFY + ymax > TROWS) ymax = TROWS - OFFY
        for (y = 0; y <= ymax; y++)
            STAGEROW[++STAGECNT] = at(y + OFFY - 1, OFFX) ESC "[48;2;0;0;0m" \
                sprintf("%*s", pad, "") ESC "[0m"
    }
    return STAGECNT
}

function at(row, col) {
    if (row < 1) row = 1
    if (col < 1) col = 1
    return ESC "[" row ";" col "H"
}

# Parse one .ans line into the grid for layer p (0 = sprite, 1 = background).
# A cell keeps its glyph plus the fg/bg palette slots in force at that cell, so
# backgrounds drawn with colour-as-background work exactly like backgrounds
# drawn with colour-as-foreground glyphs.
function parse(text, p,   n, k, s, h, q, m, i, L, cnt, y, x, g) {
    y = FNR
    x = 0
    n = split(text, seg, ESC)

    for (k = 2; k <= n; k++) {
        s = seg[k]
        h = index(s, "m")
        if (h == 0) continue                       # not an SGR; nothing to do

        prm = substr(s, 1, h - 1)
        glyphs = substr(s, h + 1)

        if (substr(prm, 1, 5) == "[38;2") {
            m = split(substr(prm, 7), q, ";")
            if (m >= 3) FG = colour(q[1] + 0, q[2] + 0, q[3] + 0, "f")
        } else if (substr(prm, 1, 5) == "[48;2") {
            m = split(substr(prm, 7), q, ";")
            if (m >= 3) BG = colour(q[1] + 0, q[2] + 0, q[3] + 0, "b")
        } else if (substr(prm, 1, 5) == "[38;5") {
            m = split(substr(prm, 6), q, ";")
            if (m >= 1) FG = x256(q[1] + 0, "f")
        } else if (substr(prm, 1, 5) == "[48;5") {
            m = split(substr(prm, 6), q, ";")
            if (m >= 1) BG = x256(q[1] + 0, "b")
        } else if (prm == "[39") {
            FG = 0
        } else if (prm == "[49") {
            BG = 0
        } else if (prm == "[0" || prm == "[") {
            FG = 0; BG = 0
            ATTR = 0
        } else if (prm ~ /^\[[0-9;]*$/) {
            # bold/dim/italic...: remembered, applied when the cell is drawn
            if (prm ~ /(^|\[|;)1(;|$)/ || prm == "[1") ATTR = 1
            else if (prm ~ /(^|\[|;)2(;|$)/ || prm == "[2") ATTR = 2
            else if (prm ~ /(^|\[|;)3(;|$)/ || prm == "[3") ATTR = 3
        }

        if (glyphs == "") continue

        L = glen(glyphs)
        cnt = length(glyphs) / L
        for (i = 0; i < cnt; i++) {
            x++
            g = substr(glyphs, i * L + 1, L)
            GL[y, x, p] = g
            GF[y, x, p] = FG
            GB[y, x, p] = BG
            GA[y, x, p] = ATTR
        }
    }

    if (x > W[p]) W[p] = x
    if (y > H[p]) H[p] = y
}

BEGIN {
    ESC = sprintf("%c", 27)
    SC = "\034"                       # separator for cache keys
    B1 = sprintf("%c", 127)
    B2 = sprintf("%c", 223)
    B3 = sprintf("%c", 239)

    FRAMES      = FRAMES + 0
    FRAME0      = FRAME0 + 0
    FRAME_LAST  = FRAME_LAST + 0
    SCALE0      = SCALE0 + 0
    SCALE1      = SCALE1 + 0
    GAMMA       = GAMMA + 0
    OFFX        = OFFX + 0
    OFFY        = OFFY + 0
    TCOLS       = TCOLS + 0
    TROWS       = TROWS + 0
    HAS_BG      = HAS_BG + 0
    PAINT_STAGE = PAINT_STAGE + 0
    STATIC      = STATIC + 0
    SEP         = SEP + 0
    PAINT_FIRST = PAINT_FIRST + 0
    HASKEY      = HASKEY + 0
    KEYFLOOD    = KEYFLOOD + 0
    KEYR        = KEYR + 0
    KEYG        = KEYG + 0
    KEYB        = KEYB + 0

    if (FRAMES < 1) FRAMES = 1
    if (FRAME0 < 1) FRAME0 = 1
    if (FRAME_LAST < FRAME0) FRAME_LAST = FRAME0
    if (GAMMA <= 0) GAMMA = 1
    if (SCALE0 <= 0) SCALE0 = 1
    if (SCALE1 <= 0) SCALE1 = 1

    DY[0] = -1; DX[0] = 0; DY[1] = 1; DX[1] = 0
    DY[2] = 0; DX[2] = -1; DY[3] = 0; DX[3] = 1
    NPAL = 0; FI = 0; FG = 0; BG = 0; ATTR = 0
    W[0] = 0; H[0] = 0; W[1] = 0; H[1] = 0
}

FNR == 1 { FI++ }

{
    # the sprite is the last file; a background, when given, comes first
    parse($0, (HAS_BG && FI == 1) ? 1 : 0)
}

END {
    if (H[0] == 0 || W[0] == 0) {
        print "appear.awk: no .ans cells found in " BG > "/dev/stderr"
        exit 1
    }

    h = H[0]; w = W[0]

    # ---- transparency (alpha) map
    # KEYFLOOD: seed from the border and grow through key-coloured cells only,
    # so background black around the character disappears while black inside
    # her silhouette (gaps between hair strands, eye detail) is kept.
    if (HASKEY) {
        if (KEYFLOOD) {
            nq = 0
            for (y = 1; y <= h; y++)
                for (x = 1; x <= w; x++) {
                    if (!((y, x, 0) in GL) || !iskey(y, x, 0)) continue
                    if (y == 1 || y == h || x == 1 || x == w) {
                        KEYT[y, x] = 1
                        QY[++nq] = y; QX[nq] = x
                    }
                }
            for (head = 1; head <= nq; head++) {
                y = QY[head]; x = QX[head]
                for (d = 0; d < 4; d++) {
                    ny = y + DY[d]; nx = x + DX[d]
                    if (ny < 1 || ny > h || nx < 1 || nx > w) continue
                    if ((ny, nx) in KEYT) continue
                    if (!((ny, nx, 0) in GL) || !iskey(ny, nx, 0)) continue
                    KEYT[ny, nx] = 1
                    QY[++nq] = ny; QX[nq] = nx
                }
            }
        } else {
            # classic chroma key: every cell of that colour, holes included
            for (y = 1; y <= h; y++)
                for (x = 1; x <= w; x++)
                    if (((y, x, 0) in GL) && iskey(y, x, 0)) KEYT[y, x] = 1
        }
    }

    # ---- the settled footprint, in cells (used to place and to size the stage)
    SW = int(w * SCALE1 + 0.5); if (SW < 1) SW = 1
    SH = int(h * SCALE1 + 0.5); if (SH < 1) SH = 1

    # ---- where the sprite stands.
    # Centre on the footprint at the *settled* scale, not on the art's width:
    # rounding the zoom to whole cells means the last frame is a cell or two
    # off the art size, and centring on the art would leave her a cell askew.
    if (OFFX <= 0) OFFX = (TCOLS > SW) ? int((TCOLS - SW) / 2) + 1 : 1
    if (OFFY <= 0) OFFY = (TROWS > SH + 1) ? TROWS - SH - 1 : 1

    # ---- the stage layer: built once, painted on the frame that opens the
    # animation (see PAINT_FIRST).  It lives in its own function because it
    # walks the same y/x/out names as the sprite renderer: sharing them here
    # silently corrupted the first sprite row.
    buildstage()
    # Paint the stage now, before a single sprite frame is rendered.  Deferring
    # it to the emit loop meant the screen stayed black for the whole render
    # (~400ms with a 197-wide background) with nothing on it but the clear.
    if (PAINT_STAGE && SEP) {
        for (y = 1; y <= STAGECNT; y++) printf "%s\n", STAGEROW[y]
        printf "%s\n", sprintf("%c", 30)
        fflush()
    }

    # ---- animation curve
    for (f = FRAME0; f <= FRAME_LAST; f++) {
        t = f / FRAMES
        alpha = t ^ GAMMA
        e = 1 - (1 - t) * (1 - t)             # ease-out: settles, no snap
        sc = SCALE0 + (SCALE1 - SCALE0) * e


        # ---- sprite palette, dimmed by this frame's alpha
        for (c = 1; c <= NPAL; c++)
            DIMF[c] = ESC "[38;2;" int(PR[c] * alpha + 0.5) ";" \
                              int(PG[c] * alpha + 0.5) ";" \
                              int(PB[c] * alpha + 0.5) "m"

        # ---- the sprite's footprint at this scale.
        # DW/DH are how many terminal cells she covers, and the resample maps
        # each of those onto the art.  Scaling *up* has to grow the footprint
        # and resample only inside the cells that land on the art -- scaling
        # just the source coordinates would sample sparsely and leave her the
        # same size, which is what --scale used to do.
        DW = int(w * sc + 0.5)
        DH = int(h * sc + 0.5)
        if (DW < 1) DW = 1
        if (DH < 1) DH = 1

        # Anchored at the feet and horizontally centred, like a sprite standing
        # on the same spot: growing makes her grow upwards, not crop her shoes.
        # The box is placed at the *settled* size, so a frame that is still
        # short has to sit at the bottom of its own box rather than the top --
        # otherwise her feet sink a row per frame as she grows.
        SY0 = OFFY + SH - DH
        SX0 = OFFX + int((SW - DW) / 2)
        if (SX0 < 1) SX0 = 1
        cy = h
        cx = (w + 1) / 2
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

        # ---- sprite layer
        # Transparent cells are skipped with a cursor move, never painted.  A
        # painted " " carries the current SGR with it, so writing spaces would
        # smear the last sprite colour (usually the box's black) across the
        # stage -- which is exactly what a black box over a background is.
        # clamp the drawn extent once, rather than testing every cell: a run
        # of opaque cells used to be able to walk straight off the right edge,
        # because only the *start* of a run was checked.
        DWX = (TCOLS > 0) ? TCOLS - SX0 + 1 : DW
        if (DWX > DW) DWX = DW
        if (DWX < 0) DWX = 0
        DHY = (TROWS > 0) ? TROWS - SY0 + 1 : DH
        if (DHY > DH) DHY = DH
        if (DHY < 0) DHY = 0

        for (y = 1; y <= DHY; y++) {
            sy = SY[y]
            out = ""
            x = 1
            xs = 0
            while (x <= DWX) {
                if (!opaque(sy, SX[x])) { x++; continue }   # skip the gap

                # start of an opaque run: jump there instead of painting over
                if (!xs) xs = x + SX0 - 1
                out = out at(y + SY0 - 1, x + SX0 - 1)
                cf = 0; cb = 0; ca = 0
                while (x <= DWX && opaque(sy, SX[x])) {
                    sx = SX[x]
                    out = out cellSGR(sy, sx, cf, cb, ca)
                    cf = SGRC[1]; cb = SGRC[2]; ca = SGRC[3]
                    out = out GL[sy, sx, 0]
                    x++
                }
            }
            YR[f, y] = out ESC "[0m"
            XS[f, y] = out
            X0[f, y] = xs ? xs : SX0
            ROWS_OF[f] = y
        }
        NFR = f
    }

    # ---- emit.  Pacing belongs to the caller: a sleep per frame from in here
    # costs a fork and drifts, and it is the wrong unit for a 4ms frame anyway.
    #
    # Everything is written and flushed straight away.  mawk's stdout is block
    # buffered, so leaving the flush to awk's exit meant the pacer sat waiting
    # for ~400ms of render before the first row of it could be shown.
    # One line per terminal row, one marker line per frame.  Line-delimited
    # output matters: bash's `read` buffers by newline, but has to read a
    # custom -d delimiter one byte at a time, which turns a 25KB frame into
    # ~25K syscalls and makes fast animations run slow.
    RSCH = sprintf("%c", 30)
    for (f = FRAME0; f <= FRAME_LAST; f++) {
        # the stage is already out (see above); --static still emits it here,
        # in stream order, because there is no pacer to show it early to
        if (!SEP && PAINT_STAGE && PAINT_FIRST && f == FRAME0)
            for (y = 1; y <= STAGECNT; y++) printf "%s", STAGEROW[y]
        # Rows are newline-delimited for the pacer (bash reads by newline),
        # but the newline is a transport detail: printing it to a terminal
        # scrolls the screen when a row ends in the bottom-right cell, which
        # smears the composited frames.  --static writes no newlines at all.
        for (y = 1; y <= ROWS_OF[f]; y++) {
            # the row already opens with its own cursor move
            if (SEP) printf "%s\n", XS[f, y]
            else     printf "%s", YR[f, y]
        }
        if (SEP) printf "%s\n", RSCH
        fflush()
    }
}
