"""Run from the repository root on macOS with Docker running."""
import subprocess as sp, os, json, time, tempfile, shutil, http.client, threading, uuid
from pathlib import Path
def run(*cmd):
    return sp.check_output(cmd, text=True).strip()
def report(*args):
    print(*args, flush=True)
def exercise(root, container):
    port = int(run('docker','port',container,'80/tcp').split(':')[-1])
    conn = http.client.HTTPConnection('127.0.0.1',port,timeout=10)
    def post(path,data,key=None):
        headers={'Content-Type':'application/json'}
        if key: headers['X-Gotify-Key']=key
        else: headers['Authorization']='Basic '+__import__('base64').b64encode(b'admin:local-test-only').decode()
        conn.request('POST','/'+path,json.dumps(data),headers)
        res=conn.getresponse()
        payload=res.read()
        assert res.status in (200,201), res.status
        return json.loads(payload)
    time.sleep(2)
    client=post('client',{'name':'stress'})['token']
    apps=[post('application',{'name':name},client)['token'] for name in ['Media','Monitoring','Backups','Builds']]
    def send(start):
        for n in range(start, start+(200 if start else 2000)):
            post('message',{'title':f'Job {n}', 'message':'**Completed**\n'+('Status and metrics for worker node. '*8),'priority':n%11},apps[n%4])
    send(0)
    report('seeded',run('sw_vers','-productVersion'),run('sysctl','-n','machdep.cpu.brand_string'),run('sysctl','-n','hw.memsize'))
    marker=root/'progress'
    proc=sp.Popen([str(root/'Stress.app/Contents/MacOS/GotifyDesktop')],env=dict(os.environ,STRESS_CLIENT=client,STRESS_URL=f'http://127.0.0.1:{port}',STRESS_MARKER=str(marker)),stdout=sp.DEVNULL,stderr=sp.DEVNULL)
    pid=str(proc.pid)
    samples=[]
    helpers=set()
    start=time.monotonic()
    def monitor():
        while proc.poll() is None:
            stats=run('ps','-p',pid,'-o','%cpu=,rss=').split()
            helpers.update(sp.run(["pgrep","-P",pid],text=True,capture_output=True).stdout.split())
            if stats: samples.append([float(stats[0]),int(stats[1])])
            time.sleep(1)
    threading.Thread(target=monitor,daemon=True).start()
    def sample(name):
        out=sp.run(['vmmap','-summary',pid],capture_output=True,text=True)
        report(round(time.monotonic()-start),name,[s.strip() for s in out.stdout.splitlines() if 'Physical footprint' in s], 'cpu mean/peak',round(sum(v[0] for v in samples)/len(samples),1),max(v[0] for v in samples),'rss peak KiB',max(v[1] for v in samples))
        samples.clear()
    try:
        for i in range(4):
            expected='ready' if i==0 else f'round-{i}-2000'
            if i: send(2000+200*(i-1))
            for _ in range(1200):
                if proc.poll() is not None: raise RuntimeError('app exited')
                status=marker.read_text() if marker.exists() else ''
                if status==expected: break
                if status.startswith('timeout'): raise RuntimeError(status)
                time.sleep(.1)
            else: raise RuntimeError('missing checkpoint '+expected)
            if not i: time.sleep(4)
            sample(expected)
        time.sleep(35)
        sample('idle')
        report('observed child PIDs',len(helpers))
        check=sp.run(['leaks','-quiet',pid],capture_output=True,text=True)
        report('leaks',check.returncode,[s[:180] for s in check.stdout.splitlines() if 'leak' in s.lower()][:8],check.stderr[:300])
        (Path('.build')/'stress-leaks.txt').write_text(check.stdout)
    finally:
        proc.terminate()
        proc.wait(timeout=10)
build=['swift','build','--arch','arm64','-c','release','--scratch-path','.build/stress-build','-Xswiftc','-DGOTIFY_STRESS']
sp.check_call(build)
with tempfile.TemporaryDirectory() as tmp:
    root=Path(tmp)
    app=root/'Stress.app'
    shutil.copytree('.build/Gotify Swift Dev.app',app)
    shutil.copy2(Path(run(*build,'--show-bin-path'))/'GotifyDesktop',app/'Contents/MacOS/GotifyDesktop')
    identity='net.gotify.desktop.stress.'+uuid.uuid4().hex
    run('plutil','-replace','CFBundleIdentifier','-string',identity,str(app/'Contents/Info.plist'))
    run('codesign','--force','--sign','-',str(app))
    container=run('docker','run','-d','--rm','-p','127.0.0.1::80','-e','GOTIFY_DEFAULTUSER_PASS=local-test-only','gotify/server:2.9.0')
    try: exercise(root,container)
    finally:
        run('docker','stop',container)
        shutil.rmtree(Path.home()/'Library/Application Support'/identity, ignore_errors=True)
        sp.run(['defaults','delete',identity],stderr=sp.DEVNULL)
