# Dim a fully composed ANSI frame, including the background, sprites and UI.
# Scene frames contain cursor escapes as well as SGR; preserve all non-colour
# controls and scale foreground and background independently toward black.
BEGIN { ESC=sprintf("%c",27); white=int(255*LEVEL+0.5) }
{
    n=split($0, parts, ESC)
    printf "%s", parts[1]
    for (i=2; i<=n; i++) {
        s=parts[i]
        if (match(s, /^\[(38|48);2;[0-9]+;[0-9]+;[0-9]+m/)) {
            sgr=substr(s,2,RLENGTH-2); split(sgr,v,";")
            printf "%s[%s;2;%d;%d;%dm", ESC,v[1],int(v[3]*LEVEL+0.5),int(v[4]*LEVEL+0.5),int(v[5]*LEVEL+0.5)
            printf "%s", substr(s,RLENGTH+1)
        } else if (substr(s,1,3)=="[0m") {
            printf "%s[0m%s[38;2;%d;%d;%dm%s[48;2;0;0;0m%s", ESC,ESC,white,white,white,ESC,substr(s,4)
        } else if (substr(s,1,4)=="[39m") {
            printf "%s[38;2;%d;%d;%dm%s",ESC,white,white,white,substr(s,5)
        } else if (substr(s,1,4)=="[49m") {
            printf "%s[48;2;0;0;0m%s",ESC,substr(s,5)
        } else printf "%s%s",ESC,s
    }
}
