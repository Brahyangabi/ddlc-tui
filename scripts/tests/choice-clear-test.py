#!/usr/bin/env python3
"""The selected menu is replaced by the stage before branch commands run."""
import codecs, os, pty, re, select, tempfile, time
from pathlib import Path
root = Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as d:
    tmp = Path(d); scene = tmp/'scene.txt'
    scene.write_text('bg clubroom\ncast natsuki\ntext BASELINE\nchoice text: Choose\nchoice Sayori=_pause 1800_ _text SELECTED_LINE_\nchoice Natsuki=_text OTHER_\n')
    env = dict(os.environ, DDLC_FS_DIR=str(tmp/'fs'), DDLC_TYPE_MS='0', TERM='xterm')
    args = [str(root/'scripts/scene.sh'), '--cols','80','--rows','24','--frames','1','--move-ms','0','--appear-ms','0',str(scene)]
    pid,fd = pty.fork()
    if pid == 0: os.execve(args[0],args,env)
    cells = [[[' ',None] for _ in range(80)] for _ in range(24)]
    raw=bytearray(); pending=''; row=col=0; bg=None
    decoder=codecs.getincrementaldecoder('utf-8')('replace')
    def consume(data):
        global pending,row,col,bg
        s=pending+decoder.decode(data); pending=''; i=0
        while i<len(s):
            if s[i:i+2]=='\x1b[':
                m=re.match(r'\x1b\[([0-9;?]*)([A-Za-z])',s[i:])
                if not m: pending=s[i:]; break
                arg,code=m.groups(); i+=len(m.group())
                if code=='H':
                    try: row,col=(int(x)-1 for x in arg.split(';'))
                    except ValueError: pass
                elif code=='m':
                    v=[int(x or 0) for x in arg.split(';')]
                    if v==[0]: bg=None
                    elif len(v)>=5 and v[:2]==[48,2]: bg=tuple(v[2:5])
                elif code=='K' and 0<=row<24:
                    for j in range(max(0,col),80): cells[row][j]=[' ',bg]
            elif s[i]=='\x1b':
                if i+1==len(s): pending=s[i:]; break
                i+=2
            elif s[i]=='\r': col=0; i+=1
            elif s[i]=='\n': row+=1; i+=1
            else:
                if 0<=row<24 and 0<=col<80: cells[row][col]=[s[i],bg]
                col+=1; i+=1
    def pump(t=.3):
        end=time.monotonic()+t
        while time.monotonic()<end:
            if select.select([fd],[],[],.05)[0]:
                try: data=os.read(fd,65536); raw.extend(data); consume(data)
                except OSError: break
    def wait(token):
        end=time.monotonic()+15
        while token not in raw and time.monotonic()<end: pump(.1)
        assert token in raw,(token,bytes(raw[-1000:]))
    def send(k,t=.35): os.write(fd,k); pump(t)
    try:
        wait(b'BASELINE'); pump(.4)
        baseline=[[tuple(c) for c in line] for line in cells[:12]]
        send(b'\n'); wait(b'Choose'); send(b'\x1b[A'); send(b'\x1b[A')
        assert any(c[1] in ((255,182,215),(255,225,238)) for line in cells[:12] for c in line)
        send(b'\n',.7) # the first command is a pause, so no later redraw can hide a bug
        assert b'SELECTED_LINE' not in raw
        assert [[tuple(c) for c in line] for line in cells[:12]] == baseline, 'choice overlay did not restore the original stage and cast'
        wait(b'SELECTED_LINE'); send(b'q'); _,status=os.waitpid(pid,0); pid=0
        assert os.waitstatus_to_exitcode(status)==0
    finally:
        if pid: os.kill(pid,9); os.waitpid(pid,0)
        os.close(fd)
print('Choice overlay clears immediately and restores background and cast')
