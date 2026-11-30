# Crossfade two composed terminal frames, preserving the stage behind a modal.
# Inputs are complete ANSI frames (cursor moves, SGR and UTF-8 cells), not art
# files. Each frame begins on a blank black screen. In the midpoint a terminal
# can show only one glyph, so the glyph switches while both colours interpolate.
BEGIN { E=sprintf("%c",27); B1=sprintf("%c",127); B2=sprintf("%c",223); B3=sprintf("%c",239) }
function rgb(r,g,b) { return r ";" g ";" b }
function sgr(s,  a,n,i,k,v) {
    n=split(s,a,";")
    for (i=1;i<=n;i++) {
        k=a[i]+0
        if (k==0) { fg="255;255;255"; bg="0;0;0" }
        else if ((k==38 || k==48) && a[i+1]==2 && i+4<=n) {
            v=rgb(a[i+2],a[i+3],a[i+4]); if(k==38) fg=v; else bg=v; i+=4
        } else if(k==39) fg="255;255;255"
        else if(k==49 || k==40) bg="0;0;0"
    }
}
function text(s,  i,c,n) {
    for(i=1;i<=length(s);i+=n) {
        c=substr(s,i,1); n=1
        if(c=="\n") { row++; continue }
        if(c=="\r") { col=1; continue }
        if(c < " ") continue
        if(c>B1) { if(c<=B2)n=2; else if(c<=B3)n=3; else n=4 }
        if(row>=1 && row<=ROWS && col>=1 && col<=COLS) {
            G[file,row,col]=substr(s,i,n); F[file,row,col]=fg; B[file,row,col]=bg
        }
        col++
    }
}
FNR==1 { file++; row=col=1; fg="255;255;255"; bg="0;0;0" }
{
    count=split($0,parts,E); text(parts[1])
    for(j=2;j<=count;j++) {
        s=parts[j]
        if(match(s,/^\[[0-9;?]*[A-Za-z]/)) {
            ctl=substr(s,1,RLENGTH); tail=substr(s,RLENGTH+1); kind=substr(ctl,length(ctl),1)
            param=substr(ctl,2,length(ctl)-2)
            if(kind=="m") sgr(param)
            else if(kind=="H" || kind=="f") { split(param,p,";"); row=p[1]+0; col=p[2]+0; if(row<1)row=1; if(col<1)col=1 }
            else if(kind=="K") for(x=col;x<=COLS;x++) { G[file,row,x]=" "; F[file,row,x]=fg; B[file,row,x]=bg }
            text(tail)
        } else if(length(s)>0) text(substr(s,2))
    }
}
function mix(a,b,t,  x,y,r,g,bl) {
    if(a=="")a="0;0;0"; if(b=="")b="0;0;0"
    split(a,x,";"); split(b,y,";")
    r=int(x[1]*(1-t)+y[1]*t+0.5); g=int(x[2]*(1-t)+y[2]*t+0.5); bl=int(x[3]*(1-t)+y[3]*t+0.5)
    return rgb(r,g,bl)
}
END {
    for(y=1;y<=ROWS;y++) {
        printf "%s[%d;1H",E,y; lastf=lastb=""
        for(x=1;x<COLS;x++) {
            g=G[(LEVEL<0.5 ? 1 : 2),y,x]; if(g=="")g=" "
            f=mix(F[1,y,x],F[2,y,x],LEVEL); b=mix(B[1,y,x],B[2,y,x],LEVEL)
            if(f!=lastf) { printf "%s[38;2;%sm",E,f; lastf=f }
            if(b!=lastb) { printf "%s[48;2;%sm",E,b; lastb=b }
            printf "%s",g
        }
    }
    printf "%s[0m",E
}
