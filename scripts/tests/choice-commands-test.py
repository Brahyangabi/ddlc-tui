#!/usr/bin/env python3
"""Selected choice commands run in order and a save resumes within the branch."""
import os, pty, select, subprocess, tempfile, time
from pathlib import Path
root=Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as d:
    tmp=Path(d); scene=tmp/'scene.txt'; dest=tmp/'target_with_underscore.txt'
    dest.write_text('text DESTINATION_MARKER\n')
    scene.write_text(f'choice text: Choose\nchoice Test=_text FIRST_MARKER_ _text SECOND_MARKER_ _continuemusic_ _next {dest}_\ntext WRONG_MARKER\n')
    env=dict(os.environ,DDLC_FS_DIR=str(tmp/'fs'),DDLC_TYPE_MS='0',TERM='xterm')
    args=[str(root/'scripts/scene.sh'),'--cols','80','--rows','24','--frames','1','--move-ms','0','--appear-ms','0',str(scene)]
    pid,fd=pty.fork()
    if pid==0: os.execve(args[0],args,env)
    raw=bytearray()
    def pump(t=.4):
        end=time.monotonic()+t
        while time.monotonic()<end:
            if select.select([fd],[],[],.05)[0]:
                try: raw.extend(os.read(fd,65536))
                except OSError: break
    def wait(token, count=1):
        end=time.monotonic()+12
        while raw.count(token)<count and time.monotonic()<end: pump(.1)
        assert raw.count(token)>=count,(token,bytes(raw[-2000:]))
    def send(b,t=.4): os.write(fd,b); pump(t)
    try:
        wait(b'Choose'); send(b'\x1b[A'); send(b'\n'); wait(b'FIRST_MARKER')
        send(b'\n'); wait(b'SECOND_MARKER')
        send(b'\x1b[B'); send(b'\n'); wait(b'What slot to save?'); send(b'1'); send(b'\n',1)
        save=tmp/'fs/game/saves/save-slot-1.txt'
        assert 'choice_line=1\nchoice_index=0\nchoice_step=2\n' in save.read_text(),save.read_text()
        send(b'\x1b[C'); send(b'\n'); wait(b'What slot to load?')
        count=raw.count(b'SECOND_MARKER'); send(b'1'); send(b'\n',1); wait(b'SECOND_MARKER',count+1)
        send(b'\n'); wait(b'DESTINATION_MARKER'); assert b'WRONG_MARKER' not in raw
        send(b'q'); _,status=os.waitpid(pid,0); pid=0; assert os.waitstatus_to_exitcode(status)==0
    finally:
        if pid:
            os.kill(pid,9); os.waitpid(pid,0)
        os.close(fd)
print('Choice command ordering, underscore paths and branch save/load passed')
