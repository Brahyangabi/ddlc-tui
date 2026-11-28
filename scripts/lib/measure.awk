# measure.awk -- how big is a .ans sprite, in terminal cells?
#
# Prints "<width> <height>".  Used by scene.sh to place characters and to know
# where the bottom of the screen is for them.
#
# The .ans files are one line per terminal row, each carrying its own SGR runs,
# so the width is the number of glyphs across all runs of the widest line.
# Braille glyphs are 3 bytes; anything else is counted at 1, 2 or 3 bytes by the
# same lead-byte rule the renderer uses.

BEGIN {
    ESC = sprintf("%c", 27)
    B1 = sprintf("%c", 127)
    B2 = sprintf("%c", 223)
    B3 = sprintf("%c", 239)
    rows = 0
    maxw = 0
}

{
    rows++
    w = 0
    n = split($0, seg, ESC)
    for (k = 2; k <= n; k++) {
        s = seg[k]
        h = index(s, "m")
        if (h == 0) continue
        g = substr(s, h + 1)
        while (g != "") {
            c = substr(g, 1, 1)
            if (c <= B1) l = 1
            else if (c <= B2) l = 2
            else if (c <= B3) l = 3
            else l = 4
            w++
            g = substr(g, l + 1)
        }
    }
    if (w > maxw) maxw = w
}

END { print maxw, rows }
