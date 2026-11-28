# measure.awk -- how big is a .ans sprite, in terminal cells?
#
# Prints "<left> <right> <top> <bottom> <width> <height>", where the numbers
# describe the sprite's *ink* -- the pixels that are not the black box.  These
# files are mostly black padding (natsuki's art is 41 cells wide inside a
# 75-cell file), and laying characters out by file width makes sprites look
# twice as big as they are, so the layout needs the real extent.
#
# Columns are 1-based and are the cell positions within the file, which is what
# the renderer draws, so a placement can be shifted by (left-1) and comes out
# centred on the character rather than on her padding.

BEGIN {
    ESC = sprintf("%c", 27)
    B1 = sprintf("%c", 127)
    B2 = sprintf("%c", 223)
    B3 = sprintf("%c", 239)
    rows = 0
    maxw = 0
    minx = 0; maxx = 0; miny = 0; maxy = 0
}

{
    rows++
    x = 0
    n = split($0, seg, ESC)
    for (k = 2; k <= n; k++) {
        s = seg[k]
        h = index(s, "m")
        if (h == 0) continue
        prm = substr(s, 1, h - 1)
        g = substr(s, h + 1)

        # the key colour: no colour set at all, or the explicit black these
        # files are drawn on
        black = 0
        if (prm ~ /^\[38;2;0;0;0$/ || prm ~ /^\[48;2;0;0;0$/) black = 1
        if (prm ~ /^\[0$/ || prm ~ /^\[$/) black = 1
        if (prm ~ /^\[39$/) black = 1

        while (g != "") {
            c = substr(g, 1, 1)
            if (c <= B1) l = 1
            else if (c <= B2) l = 2
            else if (c <= B3) l = 3
            else l = 4
            glyph = substr(g, 1, l)
            g = substr(g, l + 1)
            x++
            if (x > maxw) maxw = x
            # a braille blank (U+2800) is empty too
            if (!black && glyph != BLANK && glyph != " ") {
                if (minx == 0 || x < minx) minx = x
                if (x > maxx) maxx = x
                if (miny == 0 || rows < miny) miny = rows
                if (rows > maxy) maxy = rows
            }
        }
    }
}

END {
    BLANK = sprintf("%c%c%c", 0xE2, 0xA0, 0x80)   # U+2800 BRAILLE PATTERN BLANK
    print minx + 0, maxx + 0, miny + 0, maxy + 0, \
          (maxx ? maxx - minx + 1 : 0), (maxy ? maxy - miny + 1 : 0)
}
