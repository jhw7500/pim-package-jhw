#!/usr/bin/env bash
# 격리된 ARM64 VSD에서 버전 선택과 정상 종료 뒤 재기동을 확인한다.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
bin=${VSD_BIN:-"$root/release/pim/usr/local/bin/vsd"}
test -x "$bin"
docker run --rm -i --network none --platform linux/arm64 --read-only \
    --tmpfs /run --tmpfs /tmp --tmpfs /var/lib/dpkg --cap-drop=ALL \
    --security-opt=no-new-privileges --pids-limit=72 -e LD_LIBRARY_PATH=/test \
    -v "$bin:/test/vsd:ro" -v "$root/vsd/libpiencrypt.so.0:/test/libpiencrypt.so.0:ro" \
    pim-builder-ubuntu20.04-arm64 /usr/bin/python3 -B -u - <<'PY'
import json
import socket
import stat
import subprocess
import time
import unittest
from pathlib import Path

pipe = Path('/run/vsd.pipe')
status = Path('/var/lib/dpkg/status')
installed = 'Status: install ok installed\n'
package = 'Package: pim-mp\n'
version = '1.0.0.14+wdt3'
target = package + installed + 'Version: ' + version + '\n'
other = 'Package: pim-other\n' + installed + 'Version: 0.0.1\n'


class VsdTest(unittest.TestCase):
    def start(self):
        proc = subprocess.Popen(['/test/vsd'], stdout=subprocess.DEVNULL)
        self.addCleanup(self.stop, proc)
        return proc

    def stop(self, proc):
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=5)

    def connect(self, proc):
        for _ in range(100):
            self.assertIsNone(proc.poll(), 'VSD exited before accepting requests')
            try:
                return socket.create_connection(('127.0.0.1', 10008), timeout=3)
            except ConnectionRefusedError:
                time.sleep(.05)
        self.fail('VSD startup timed out')

    def request(self, client, name):
        client.sendall(json.dumps({'REQ': name, 'DATA': {}}).encode())
        buf = b''
        while len(buf) < 8192:
            part = client.recv(4096)
            self.assertTrue(part, 'VSD closed the connection')
            buf += part
            try:
                reply = json.loads(buf)
            except json.JSONDecodeError:
                continue
            self.assertEqual(reply['REP'], name)
            return reply['RET'], reply['DATA']
        self.fail('oversize reply')

    def quit(self, proc):
        pipe.write_text('quit\n')
        self.assertEqual(proc.wait(timeout=5), 0)
        self.assertFalse(pipe.exists())

    def test_version(self):
        pipe.touch()
        proc = self.start()
        with self.connect(proc) as client:
            cases = [
                ('exact', target, version),
                ('prefix', other + '\n' + target, version),
                ('no target', other, None),
                ('longer name', target.replace('pim-mp', 'pim-mp-extra'), None),
                ('missing version', package + installed + '\n' + other, None),
                ('unpacked', target.replace('ok installed', 'ok unpacked'), None),
                ('removed', target.replace('install ok installed', 'deinstall ok config-files'), None),
                ('missing status', target.replace(installed, ''), None),
                ('held', target.replace('install ok', 'hold ok'), version),
                ('reordered', 'Version: 2\n' + package + installed.rstrip(), '2'),
                ('empty', '', None),
            ]
            for case, data, expected in cases:
                with self.subTest(case=case):
                    status.write_text(data)
                    code, info = self.request(client, 'GET_INFO')
                    self.assertEqual(code, 0)
                    self.assertEqual(info['Version'], expected)
                    self.assertIn('kernel version', info)
        self.quit(proc)

    def test_full_command_buffer(self):
        # A NUL inside a full read must not turn a longer command into quit.
        pipe.write_bytes(b'quit\n\x00' + b'x' * 4090)
        self.addCleanup(pipe.unlink, missing_ok=True)
        proc = self.start()
        with self.connect(proc) as client:
            time.sleep(.35)
            self.assertEqual(self.request(client, 'GET_UPDATE_STATUS'), (2, {}))
        with pipe.open('ab') as out:
            out.write(b'quit\n')
        self.assertEqual(proc.wait(timeout=5), 0)
        self.assertFalse(pipe.exists())

    def test_restart(self):
        pipe.touch(mode=0o600)
        for n in range(3):
            proc = self.start()
            with self.connect(proc) as client:
                self.assertEqual(self.request(client, 'GET_UPDATE_STATUS'), (2, {}))
                mode = pipe.stat().st_mode
                self.assertTrue(stat.S_ISREG(mode))
                self.assertEqual(stat.S_IMODE(mode), 0o600 if n == 0 else 0o644)
            self.quit(proc)

    def test_symlink(self):
        target = Path('/tmp/vsd-unexpected')
        pipe.symlink_to(target)
        self.addCleanup(pipe.unlink)
        self.assertEqual(self.start().wait(timeout=5), 1)
        self.assertFalse(target.exists())

    def test_invalid_path(self):
        pipe.mkdir()
        self.addCleanup(pipe.rmdir)
        self.assertEqual(self.start().wait(timeout=5), 1)


unittest.main(verbosity=2)
PY
