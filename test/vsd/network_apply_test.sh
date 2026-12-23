#!/usr/bin/env bash
# 네트워크 변경과 설정 파일 올리기 뒤에 VSD가 부르는 스크립트를 격리된 ARM64 VSD로 확인한다.
# 수동 업그레이드 표식이 있으면 init.py를 부르지 않고, 올린 설정 파일은 이름과 관계없이 edgeconf_pim.json으로 저장해야 한다(이슈 #328).
# init.py와 update_network.py는 이름만 기록하는 대역이다. CI는 VSD를 빌드하지 않으므로 로컬에서만 돈다.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
bin=${VSD_BIN:-"$root/release/pim/usr/local/bin/vsd"}
test -x "$bin"
# VSD는 올린 파일을 /shared에서 /root/shared_v로 rename한다. 두 곳이 같은 파일시스템이어야 해서 tmpfs로 나누지 않는다.
# DAC_OVERRIDE: 소유자만 읽을 수 있는 작업 폴더(umask 077)에서도 마운트한 파일을 읽는다.
docker run --rm -i --network none --platform linux/arm64 --cap-drop=ALL --cap-add=DAC_OVERRIDE \
    --security-opt=no-new-privileges --pids-limit=72 -e LD_LIBRARY_PATH=/test \
    -v "$bin:/test/vsd:ro" -v "$root/vsd/libpiencrypt.so.0:/test/libpiencrypt.so.0:ro" \
    pim-builder-ubuntu20.04-arm64 /usr/bin/python3 -B -u - <<'PY'
import json
import shutil
import socket
import subprocess
import time
import unittest
from pathlib import Path

calls = Path('/tmp/calls')
marker = Path('/opt/pim/etc/manual-upgrade.sha256')
scripts = Path('/opt/cis/bin')
shared = Path('/shared')
live = Path('/root/shared_v')
config = {'NETWORK': {'WLAN0': {'ssid': 'field'}}, 'VHL_CAM': {'fps': 15}}


class NetworkApplyTest(unittest.TestCase):
    def setUp(self):
        for folder in (shared, live):
            shutil.rmtree(folder, ignore_errors=True)
        for folder in (marker.parent, scripts, shared, live):
            folder.mkdir(parents=True, exist_ok=True)
        for name in ('init.py', 'update_network.py'):
            (scripts / name).write_text(f"open('{calls}', 'a').write('{name}\\n')\n")
        for old in (calls, marker):
            if old.exists():
                old.unlink()
        (live / 'edgeconf_pim.json').write_text(json.dumps(config))
        Path('/run/vsd.pipe').touch()
        self.proc = subprocess.Popen(['/test/vsd'], stdout=subprocess.DEVNULL)
        self.addCleanup(self.stop)

    def stop(self):
        if self.proc.poll() is None:
            self.proc.terminate()
        self.proc.wait(timeout=5)

    def request(self, name, data, ret=0):
        """요청 하나를 보내고 접속을 끊는다. VSD는 접속이 끊긴 뒤에 스크립트를 부른다."""
        for _ in range(100):
            self.assertIsNone(self.proc.poll(), 'VSD exited before accepting requests')
            try:
                client = socket.create_connection(('127.0.0.1', 10008), timeout=10)
                break
            except ConnectionRefusedError:
                time.sleep(.05)
        else:
            self.fail('VSD startup timed out')
        with client:
            client.sendall(json.dumps({'REQ': name, 'DATA': data}).encode())
            reply = json.loads(client.recv(8192))
        self.assertEqual((reply['REP'], reply['RET']), (name, ret))

    def called(self):
        return calls.read_text().split() if calls.exists() else []

    def settled_calls(self):
        """update_network.py가 불린 뒤 접속을 두 번 더 해도 호출이 늘지 않는지까지 본다."""
        limit = time.monotonic() + 15
        while 'update_network.py' not in self.called() and time.monotonic() < limit:
            time.sleep(.05)
        for _ in range(2):
            self.request('GET_INFO', {})
            time.sleep(.3)
        return self.called()

    def set_network(self):
        self.request('SET_CONFIG', {'NETWORK': {'WLAN0': {'ssid': 'changed'}}})
        saved = json.loads((live / 'edgeconf_pim.json').read_text())
        self.assertEqual(saved['NETWORK']['WLAN0']['ssid'], 'changed')

    def upload(self, stored):
        body = json.dumps(dict(config, device_id='0123456789ab'))
        (shared / 'edgeconf_new.json').write_text(body)
        self.request('UPLOAD_CONFIG', {'FNAME': 'edgeconf_new.json'})
        self.assertEqual([p.name for p in live.iterdir()], [stored])
        self.assertEqual((live / stored).read_text(), body)

    def test_marker_network_change_skips_init(self):
        marker.touch()
        self.set_network()
        self.assertEqual(self.settled_calls(), ['update_network.py'])

    def test_marker_upload_skips_init(self):
        marker.touch()
        self.upload('edgeconf_pim.json')
        self.assertEqual(self.settled_calls(), ['update_network.py'])

    def test_marker_upload_refuses_non_file(self):
        marker.touch()
        (shared / 'folder').mkdir()
        for name in ('', 'folder'):
            self.request('UPLOAD_CONFIG', {'FNAME': name}, ret=3)
            self.assertTrue((shared / 'folder').is_dir())
            self.assertEqual(json.loads((live / 'edgeconf_pim.json').read_text()), config)
        self.upload('edgeconf_pim.json')
        self.assertEqual(self.settled_calls(), ['update_network.py'])

    def test_no_marker_network_change_runs_init_first(self):
        self.set_network()
        self.assertEqual(self.settled_calls(), ['init.py', 'update_network.py'])

    def test_no_marker_upload_runs_init_first(self):
        self.upload('edgeconf_new.json')
        self.assertEqual(self.settled_calls(), ['init.py', 'update_network.py'])

    def test_other_setting_runs_nothing(self):
        self.request('SET_CONFIG', {'VHL_CAM': {'fps': 30}})
        for _ in range(2):
            time.sleep(.3)
            self.request('GET_INFO', {})
        self.assertEqual(self.called(), [])


unittest.main(verbosity=2)
PY
