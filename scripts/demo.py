#!/usr/bin/env python3
"""Launch an isolated Gotify server and app with sample messages for screenshots."""
import base64
import http.client
import json
import shutil
import subprocess
import tempfile
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PASSWORD = 'disposable-demo-only'


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def main():
    bundle = ROOT / '.build/Gotify Swift Dev.app'
    if not bundle.exists():
        subprocess.check_call([str(ROOT / 'scripts/build-app.sh'), 'release'])
    identity = 'net.gotify.desktop.demo.' + uuid.uuid4().hex
    container = None
    process = None
    with tempfile.TemporaryDirectory(prefix='gotify-demo-') as tmp:
        app = Path(tmp) / 'Gotify Demo.app'
        shutil.copytree(bundle, app, symlinks=True)
        run('plutil', '-replace', 'CFBundleIdentifier', '-string', identity, str(app / 'Contents/Info.plist'))
        run('codesign', '--force', '--deep', '--sign', '-', str(app))
        try:
            container = run('docker', 'run', '-d', '--rm', '-p', '127.0.0.1::80',
                            '-e', 'GOTIFY_DEFAULTUSER_PASS=' + PASSWORD, 'gotify/server:2.9.0')
            port = int(run('docker', 'port', container, '80/tcp').split(':')[-1])
            conn = http.client.HTTPConnection('127.0.0.1', port, timeout=3)
            for attempt in range(60):
                try:
                    conn.request('GET', '/health')
                    response = conn.getresponse()
                    response.read()
                    if response.status == 200:
                        break
                except OSError:
                    conn.close()
                time.sleep(.5)
            else:
                raise RuntimeError('Demo server did not become ready')

            def post(path, data, key=None):
                headers = {'Content-Type': 'application/json'}
                if key:
                    headers['X-Gotify-Key'] = key
                else:
                    credentials = base64.b64encode(('admin:' + PASSWORD).encode()).decode()
                    headers['Authorization'] = 'Basic ' + credentials
                conn.request('POST', '/' + path, json.dumps(data), headers)
                response = conn.getresponse()
                data = response.read()
                if response.status not in (200, 201):
                    raise RuntimeError(f'Demo server returned HTTP {response.status} for {path}')
                return json.loads(data)

            client = post('client', {'name': 'Screenshot demo'})['token']
            messages = [
                ('Backups', 'Backup complete', 'Your photos and documents were backed up successfully.', 2),
                ('Builds', 'Build passed', 'All checks passed for the latest release. Ready to ship!', 4),
                ('Home', 'Front door locked', 'The front door was locked automatically at sunset.', 1),
                ('Monitoring', 'All systems operational', 'Everything is healthy across your services.', 3),
                ('Media', 'Episode downloaded', 'Your latest episode is ready to watch tonight.', 5),
                ('Backups', 'Weekly archive ready', 'The weekly archive is available and verified.', 2),
            ]
            apps = {}
            for name, title, body, priority in messages:
                if name not in apps:
                    apps[name] = post('application', {'name': name}, client)['token']
                post('message', {'title': title, 'message': body, 'priority': priority}, apps[name])
            print(f'Demo server: http://127.0.0.1:{port}', flush=True)
            print(f'Disposable client token: {client}', flush=True)
            print('Enter these in the demo app settings, then choose Save and Connect.', flush=True)
            print('Quit the demo app or press Ctrl-C here to remove the server and demo data.', flush=True)
            process = subprocess.Popen([str(app / 'Contents/MacOS/GotifyDesktop')])
            process.wait()
        except KeyboardInterrupt:
            pass
        finally:
            if process and process.poll() is None:
                process.terminate()
                process.wait(timeout=10)
            if container:
                subprocess.run(['docker', 'stop', container], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            shutil.rmtree(Path.home() / 'Library/Application Support' / identity, ignore_errors=True)
            subprocess.run(['defaults', 'delete', identity], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(['security', 'delete-generic-password', '-s', identity], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


if __name__ == '__main__':
    main()
