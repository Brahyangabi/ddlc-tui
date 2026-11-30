#!/usr/bin/env python3
"""Poem layout, scrolling, controls, pageflip and variant music restoration."""
import os, pty, select, subprocess, tempfile, time
from pathlib import Path
root=Path(__file__).resolve().parents[2]
with tempfile.TemporaryDirectory() as d:
    tmp=Path(d); bindir=tmp/'bin'; bindir.mkdir(); (bindir/'mpv').symlink_to(root/'scripts/tests/stub-mpv')
    music=tmp/'music'; variant=music/'variants/sayori'; variant.mkdir(parents=True)
    (music/'1.04 Original.ogg').touch(); (variant/'1.04 Sayori.ogg').touch()
    env=dict(os.environ, PATH=str(bindir)+':'+os.environ['PATH'], DDLC_MUSIC_DIR=str(music), DDLC_FS_DIR=str(tmp/'fs'), DDLC_TYPE_MS='0', DDLC_MUSIC_FADE='40', DDLC_MUSIC_STEPS='2', STUB_MPV_LOG=str(tmp/'mpv.log'), TERM='xterm')
    scene=tmp/'scene.txt'; scene.write_text('bg clubroom\nplaymusic 1.04\ntext BEFORE_POEM\nreadpoem sayoripoem1.txt\ntext AFTER_POEM\n')
    args=[str(root/'scripts/scene.sh'),'--cols','80','--rows','24','--frames','1','--move-ms','0','--appear-ms','0',str(scene)]
    pid,fd=pty.fork()
    if pid==0: os.execve(args[0],args,env)
    raw=bytearray()
    def pump(t=.25):
        end=time.monotonic()+t
        while time.monotonic()<end:
            if select.select([fd],[],[],.05)[0]:
                try: raw.extend(os.read(fd,65536))
                except OSError: break
    def wait(token):
        end=time.monotonic()+20
        while token not in raw and time.monotonic()<end: pump(.1)
        assert token in raw,(token,bytes(raw[-1500:]))
    def send(key,t=.3): os.write(fd,key); pump(t)
    try:
        wait(b'BEFORE_POEM'); send(b'\n')
        # 52-column centered sheet, starts at column 15; content inset 3.
        wait(b'\x1b[3;18H\x1b[48;2;255;255;255m\x1b[38;2;0;0;0mDear Sunshine')
        assert b'\x1b[1;15H\x1b[48;2;255;255;255m' in raw
        assert b'\x1b[24;15H\x1b[48;2;255;255;255m' in raw
        # Blended intermediate frames, not a cut to white.
        assert b'\x1b[48;2;191;191;191m' in raw or b'\x1b[48;2;128;128;128m' in raw
        send(b'q'); send(b'\x1b'); assert b'AFTER_POEM' not in raw
        for _ in range(10): send(b'\x1b[B',.1)
        wait(b'I want breakfast.')
        raw.clear()
        send(b'\n'); wait(b'AFTER_POEM')
        # Both closing halves must emit intermediate blended frames: first
        # paper-to-stage, then stage-to-dialogue. A straight redraw emits none.
        assert raw.count(b'\x1b[1;1H\x1b[38;2;') >= 6, 'poem or dialogue snapped back instead of fading'
        assert b'BEFORE_POEM' in raw, 'the previous dialogue was not restored before the next line'
        send(b'q'); _,status=os.waitpid(pid,0); pid=0
        assert os.waitstatus_to_exitcode(status)==0
    finally:
        if pid: os.kill(pid,9); os.waitpid(pid,0)
        os.close(fd)
    log=(tmp/'mpv.log').read_text()
    plays=[x for x in log.splitlines() if x.startswith('PLAYING ')]
    assert len(plays)==3 and 'Original' in plays[0] and 'Sayori' in plays[1] and 'Original' in plays[2],log
    assert 'ONESHOT pageflip.ogg' in log and 'SET volume=0' in log,log
    # Resolution checks variants in their own folder, never falls back to base.
    cmd='DDLC_ROOT=$1; DDLC_MUSIC_DIR=$2; . "$1/scripts/lib/music.sh"; music_resolve 1.04 variant sayori; echo "$MUSIC_PATH"; ! music_resolve 1.04 variant missing; ! music_resolve 1.04 variant ../sayori'
    out=subprocess.check_output(['bash','-c',cmd,'test',str(root),str(music)],text=True).strip()
    assert out==str(variant/'1.04 Sayori.ogg'),out
    # Replay skips already-read poems; missing files warn and continue.
    scene.write_text('readpoem missing.txt\ntext AFTER_MISSING\n')
    run=subprocess.run(args[:-1]+['--no-wait',str(scene)],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=True)
    assert b'AFTER_MISSING' in run.stdout and b'cannot read' in run.stderr
    scene.write_text('readpoem sayoripoem1.txt\ntext AFTER_REPLAY\n')
    run=subprocess.run(args[:-1]+['--no-wait','--from-line','2',str(scene)],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE,check=True)
    assert b'AFTER_REPLAY' in run.stdout and b'Dear Sunshine' not in run.stdout
print('Poem display, scrolling, controls, pageflip, variant music and replay passed')
