#!/usr/bin/env python3
"""Scene blackout and room crossfade render real intermediate colours."""
import os, pty, re, select, subprocess, tempfile, time
from pathlib import Path
root=Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as d:
    tmp=Path(d); assets=tmp/'assets'; (assets/'bgs').mkdir(parents=True)
    for name, color in [('red','200;40;20'),('blue','40;160;200')]:
        (assets/'bgs'/f'{name}.ans').write_text((f'\x1b[38;2;{color}m⣿'*28+'\n')*8)
    first=tmp/'first.txt'; second=tmp/'second.txt'
    first.write_text(f'bg red\ntext FIRST_LINE\nbg blue\ntext SECOND_LINE\nnext {second}\n')
    second.write_text('bg red\ntext THIRD_LINE\n')
    env=dict(os.environ,DDLC_ROOT=str(assets),DDLC_FS_DIR=str(tmp/'fs'),DDLC_TYPE_MS='0',TERM='xterm')
    args=[str(root/'scripts/scene.sh'),'--cols','40','--rows','20','--frames','1','--move-ms','0','--appear-ms','0',str(first)]
    pid,fd=pty.fork()
    if pid==0: os.execve(args[0],args,env)
    raw=bytearray()
    def pump(t=.2):
        end=time.monotonic()+t
        while time.monotonic()<end:
            if select.select([fd],[],[],.05)[0]:
                try: raw.extend(os.read(fd,65536))
                except OSError: break
    def wait(token):
        end=time.monotonic()+20
        while token not in raw and time.monotonic()<end: pump(.1)
        assert token in raw,(token,bytes(raw[-1500:]))
    def colors(chunk):
        return {tuple(map(int,m)) for m in re.findall(rb'\x1b\[38;2;(\d+);(\d+);(\d+)m',chunk)}
    try:
        wait(b'FIRST_LINE'); pump(.5); raw.clear(); os.write(fd,b'\n')
        wait(b'SECOND_LINE'); pump(.5)
        mixed=colors(raw)
        assert any(40<r<200 and 40<g<160 and 20<b<200 for r,g,b in mixed), mixed
        assert (0,0,0) not in mixed, 'background transition must not dip through black'
        raw.clear(); os.write(fd,b'\n'); wait(b'THIRD_LINE'); pump(.7)
        transition=colors(raw)
        for rgb in [(32,128,160),(16,64,80),(0,0,0),(40,8,4),(120,24,12),(200,40,20)]:
            assert rgb in transition,(rgb,transition)
        os.write(fd,b'q'); _,status=os.waitpid(pid,0); pid=0
        assert os.waitstatus_to_exitcode(status)==0
    finally:
        if pid: os.kill(pid,9); os.waitpid(pid,0)
        os.close(fd)
    # No-wait remains immediate and does not inject intermediate frames.
    out=subprocess.check_output(args[:-1]+['--no-wait',str(first)],env=env,timeout=15)
    assert b'FIRST_LINE' in out and b'SECOND_LINE' in out and b'THIRD_LINE' in out
    assert (32,128,160) not in colors(out)
    # Dim foreground, background and default UI text without touching cursor movement.
    frame=b'\x1b[0m\x1b[3;4H\x1b[38;2;200;100;50mX\x1b[48;2;100;60;20mY'
    dim=subprocess.check_output(['awk','-v','LEVEL=0.5','-f',str(root/'scripts/lib/fade-frame.awk')],input=frame)
    for expected in (b'\x1b[3;4H',b'\x1b[38;2;100;50;25m',b'\x1b[48;2;50;30;10m',b'\x1b[38;2;128;128;128m'):
        assert expected in dim,dim
print('Background crossfade, scene fade through black and no-wait passed')
