# body.awk -- which column of a .ans sprite is the middle of the character?
#
# Prints one number, 1-based, the column she stands on.
#
# The silhouette of a pose is not the character: an arm out or a hand on a hip
# widens it.  Aligning poses on the silhouette's centre therefore makes her
# drift -- Sayori's 3a sits three cells left of ori16.  What does not move is
# her torso, so this counts ink per column, keeps the columns carrying a real
# amount of it, and takes the middle of that run.
BEGIN { ESC = sprintf("%c", 27); B1 = sprintf("%c",127); B2 = sprintf("%c",223); B3 = sprintf("%c",239) }
{
    if ($0 == "") next
    x = 0
    n = split($0, seg, ESC)
    for (k = 2; k <= n; k++) {
        s = seg[k]
        h = index(s, "m")
        if (h == 0) continue
        prm = substr(s, 1, h - 1)
        g = substr(s, h + 1)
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
            if (!black && glyph != " ") {
                ink[x]++
                if (x > maxx) maxx = x
            }
        }
    }
}
END {
    if (maxx == 0) { print 0; exit }
    # Her body is where the ink is heavy across the whole height.  A raised arm
    # or a hand out to the side is a few cells of ink in a column; her torso is
    # most of her height.  Weighted centroid over the dense columns is stabler
    # than the run's midpoint, because a pose can add mass on one side (a hand
    # on the hip) without moving where she actually stands.
    peak = 0
    for (x = 1; x <= maxx; x++) if (ink[x] > peak) peak = ink[x]
    if (peak == 0) { print 0; exit }
    thresh = peak * 0.45
    sum = 0; wsum = 0
    for (x = 1; x <= maxx; x++) {
        if (ink[x] >= thresh) { sum += x * ink[x]; wsum += ink[x] }
    }
    if (wsum == 0) print int(maxx / 2)
    else printf "%d\n", int(sum / wsum + 0.5)
}
