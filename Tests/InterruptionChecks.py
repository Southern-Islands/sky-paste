"""Run only against a private fixture. Parent acts as a noncooperating restorer."""
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile

if not __debug__:
    raise RuntimeError("These checks require assertions")
os.umask(0o077)
exe = str(Path(sys.argv[1]).absolute())
baseline = '--baseline' in sys.argv

def run(folder, action):
    return subprocess.check_output([exe, folder, action], timeout=10, text=True).strip()

def write(path, data):
    p = path.parent / 'restore-stage'
    with p.open('xb') as stream:
        stream.write(data)
    os.replace(p, path)

def candidates(folder):
    return {f.read_bytes() for f in folder.rglob('*') if f.is_file() and f.name != '.lock'}

panel = str(Path(sys.argv[2]).absolute()) if len(sys.argv) == 4 else None
tied = panel and sys.argv[3] == "tied"

def inspect_case(root,d,before,target,mode):
    def review(action):
        status=subprocess.check_output([panel,d,action],text=True,timeout=18).strip()
        assert status=="OK",(status, [(p.name,oct(p.stat().st_mode)) for p in d.rglob("*")])
    if tied:
        review("ambiguous")
        assert not list(root.glob("*Prepared-*"))
        return
    review("cancel")
    review("cancel-final")
    assert not list(root.glob("*Prepared-*"))
    if target=="afterExchange" and mode=="kill":
        for step in ["staged","beforePublish","afterPublish","finalCheck","verified"]:
            previous=set(root.glob("*Prepared-*"))
            p=subprocess.Popen([panel,d,step],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
            try:
                assert select.select([p.stdout],[],[],18)[0] and p.stdout.readline().strip()=="paused"
                p.kill()
                assert p.wait(timeout=5)==-signal.SIGKILL
            finally:
                if p.poll() is None:
                    p.kill()
                    p.wait()
            new=set(root.glob("*Prepared-*"))-previous
            assert len(new)==1
            folder=new.pop()
            if step in ["finalCheck","verified"]:
                assert {x.name for x in folder.iterdir()}=={"History.sealed","History.recovery"}
                assert (folder/"History.sealed").read_bytes() in before
            else:
                assert {x.name for x in folder.iterdir()}=={"Selected.tmp"}
                assert (folder/"Selected.tmp").read_bytes() in before
            print("PASS output interruption",step,"quarantined")
    for index in range(len(before)):
        review(str(index))
    outputs=[p for p in root.glob("Prepared-*/History.sealed") if not (p.parent/"History.recovery").exists()]
    assert len(outputs)==len(before)
    assert {p.read_bytes() for p in outputs}==before
    assert all((p.stat().st_mode & 0o777)==0o600 and (p.parent.stat().st_mode & 0o777)==0o700 for p in outputs)
    assert all(p.stat().st_nlink==1 for p in outputs)

def exercise(target, mode):
    with tempfile.TemporaryDirectory(prefix='exchange-test-') as tmp:
        root = Path(tmp)
        d = root/'store'
        main, side = d/'History.sealed', d/'History.exchange'
        assert run(d,'old') == 'saved'
        expected = {main.read_bytes()}
        for name in ['restore','later']:
            assert run(root/name,name) == 'saved'
        restored, later = [(root/n/'History.sealed').read_bytes() for n in ('restore','later')]
        reverse = target in ['beforeRevert','afterRevert']
        p = subprocess.Popen([exe, d, 'save'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        reached = False
        try:
            while True:
                assert select.select([p.stdout], [], [], 10)[0], 'checkpoint timeout'
                step = p.stdout.readline().strip()
                if step in ['interrupted','changed','saved']:
                    assert p.wait(timeout=5) == 0
                    break
                assert step in ['beforeExchange','afterExchange','verified','beforeRevert','afterRevert'], step
                if step == 'beforeExchange':
                    expected.add(side.read_bytes())
                    if reverse:
                        write(main, restored)
                        expected.add(restored)
                if step == target:
                    reached = True
                    assert run(d, 'open') == 'busy'
                    if mode == 'kill':
                        p.kill()
                        assert p.wait(timeout=5) == -signal.SIGKILL
                        break
                    write(side if mode == 'side' else main, later)
                    expected.add(later)
                p.stdin.write('continue\n')
                p.stdin.flush()
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
        assert reached
        before = candidates(d)
        status = run(d,'open')
        lost = len(expected - before)
        if not baseline:
            assert not lost, (target, mode, lost)
            assert status == 'blocked before key', (target,mode,status)
            originals = {path: path.read_bytes() for path in d.rglob('*') if path.is_file()}
            if panel:
                inspect_case(root,d,before,target,mode)
            else:
                assert run(d,'exerciseAllChoices') == 'reviewed'
                assert {path.read_bytes() for path in root.glob('copy-*/History.sealed')} == before
            assert originals == {path: path.read_bytes() for path in d.rglob('*') if path.is_file()}
            assert candidates(d) == before
        print(('TIED' if tied else 'DISTINCT') if panel else ('BASE' if baseline else 'PASS'), target,mode,'candidates',len(expected),'missing',lost,'restart',status)

for checkpoint in ['beforeExchange','afterExchange','verified','beforeRevert','afterRevert']:
    for mode in ['kill','main','side']:
        exercise(checkpoint, mode)
