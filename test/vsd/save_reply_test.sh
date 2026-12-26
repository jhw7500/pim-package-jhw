#!/usr/bin/env bash
# 설정과 비밀번호를 저장하는 요청의 응답이 실제 결과와 같은지, 비밀번호가 명령으로 실행되지 않는지
# 격리된 ARM64 VSD 로 확인한다. 보드에 설치되는 libpiencrypt 와 실제 chpasswd 를 쓴다.
#
# CI 는 C++ 모듈을 빌드하지 않으므로 로컬에서 `./docker/build.sh vsd` 뒤에 돌린다.
# 다른 실행 파일은 VSD_BIN 으로 준다.
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
bin=${VSD_BIN:-"$root/release/pim/usr/local/bin/vsd"}
test -x "$bin"
# 계정 파일을 고치므로 컨테이너의 / 는 쓰기 가능하다. 끝나면 컨테이너째 지워진다.
# sync 는 컨테이너 안에서도 이 PC 의 디스크를 모두 비워 시험이 2분쯤 걸리게 한다. 여기서만 빈 함수로 바꾼다.
docker run --rm -i --network none --platform linux/arm64 \
    --security-opt=no-new-privileges --pids-limit=72 -e LD_LIBRARY_PATH=/test \
    -v "$bin:/test/vsd:ro" \
    -v "$root/dist/pim/usr/local/lib/libpiencrypt.so.0.0.1:/test/libpiencrypt.so.0:ro" \
    pim-builder-ubuntu20.04-arm64 /bin/sh -c '
        echo "void sync(void) {}" | gcc -shared -fPIC -o /tmp/no-sync.so -xc - &&
        LD_PRELOAD=/tmp/no-sync.so exec /usr/bin/python3 -B -u -' <<'PY'
import crypt
import ctypes
import json
import os
import resource
import signal
import socket
import subprocess
import threading
import time
import unittest
from pathlib import Path

SAVED = Path('/root/shared_v')
CONFIG = SAVED / 'edgeconf_pim.json'
PASSWD = SAVED / '.passwd'
NEXT_PASSWD = SAVED / '.passwd.new'
CONFIG_LOCK = Path('/tmp/edgeconf.lock')
PASSWD_LOCK = Path('/tmp/.passwd.lock')
MARK = Path('/tmp/executed')
OK, NOT_FOUND, WRITE_FAIL, READ_FAIL, INVALID = 0, 3, 4, 5, 6
WRONG_PASSWORD = 1
CHPASSWD = Path('/usr/sbin/chpasswd')
# popen 이 돌아오기 전에 chpasswd 가 끝난 경우를 만든다. 그때 쓰면 SIGPIPE 가 온다.
SLOW_POPEN = """
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
FILE *popen(const char *command, const char *mode) {
    FILE *(*real)(const char *, const char *) = dlsym(RTLD_NEXT, "popen");
    FILE *pipe = real(command, mode);
    usleep(300000);
    return pipe;
}
"""

# 비밀번호 파일만 절반만 써지게 한다. chpasswd 는 정상이므로 파일을 확인하지 않으면 성공으로 답한다.
SHORT_FWRITE = """
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
size_t fwrite(const void *data, size_t size, size_t count, FILE *file) {
    size_t (*real)(const void *, size_t, size_t, FILE *) = dlsym(RTLD_NEXT, "fwrite");
    if (file != stdout && file != stderr) count /= 2;
    return real(data, size, count, file);
}
"""

lib = ctypes.CDLL('/test/libpiencrypt.so.0')
subprocess.run(['useradd', 'user'], check=True)


def stored(path=PASSWD):
    buf = ctypes.create_string_buffer(4096)
    assert lib.encrypt_get_passwd(bytes(path), buf) >= 0
    return buf.value.decode(errors='replace')


def account(name):
    for line in Path('/etc/shadow').read_text().splitlines():
        fields = line.split(':')
        if fields[0] == name:
            return fields[1]
    raise AssertionError(name)


def build(name, source):
    path = f'/tmp/{name}.so'
    subprocess.run(['gcc', '-shared', '-fPIC', '-o', path, '-xc', '-', '-ldl'], input=source.encode(), check=True)
    return path


class SaveReplyTest(unittest.TestCase):
    def setUp(self):
        SAVED.mkdir(exist_ok=True)
        CONFIG.write_text('{"KEEP": 1, "GROUP": {"a": 1, "b": 2}}')
        for path in (PASSWD, NEXT_PASSWD, CONFIG_LOCK, PASSWD_LOCK, MARK):
            if path.exists():
                path.unlink()
        # 새 파일에는 초기값을 먼저 넣는다. 라이브러리는 있는 파일을 바꿀 때만 다른 값을 온전히 쓴다.
        for old, new in ((b'', b'user'), (b'user', b'first-1')):
            self.assertEqual(lib.encrypt_change_passwd(bytes(PASSWD), old, new), 0)
        subprocess.run(['chpasswd'], input=b'user:first-1\nroot:root-1\n', check=True)
        self.assertEqual(stored(), 'first-1')
        self.start()

    def start(self, limit=False, preload=''):
        Path('/run/vsd.pipe').touch()

        def no_file_writes():
            # 파일 쓰기만 실패하게 한다. 저장 공간이 찬 것과 같은 자리에서 실패한다.
            signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
            resource.setrlimit(resource.RLIMIT_FSIZE, (0, 0))

        self.proc = subprocess.Popen(['/test/vsd'], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                     env={**os.environ, 'LD_PRELOAD': f"{os.environ['LD_PRELOAD']} {preload}"},
                                     preexec_fn=no_file_writes if limit else None)
        self.locked = 0
        self.output = b''
        self.unlock_at = None
        self.reader = threading.Thread(target=self.read_output, daemon=True)
        self.reader.start()
        self.addCleanup(self.stop)

    def read_output(self):
        for line in self.proc.stdout:
            self.output += line
            if b'File Locked' in line:
                self.locked += 1
                if self.unlock_at and self.locked == self.unlock_at[0]:
                    self.unlock_at[1].unlink()

    def stop(self):
        if self.proc.poll() is None:
            self.proc.terminate()
        self.proc.wait(timeout=5)
        self.reader.join(timeout=5)
        self.proc.stdout.close()

    def ask(self, name, data):
        for _ in range(100):
            self.assertIsNone(self.proc.poll(), 'VSD exited')
            try:
                client = socket.create_connection(('127.0.0.1', 10008), timeout=10)
                break
            except ConnectionRefusedError:
                time.sleep(.05)
        else:
            self.fail('VSD startup timed out')
        with client:
            client.sendall(json.dumps({'REQ': name, 'DATA': data}).encode())
            reply = client.recv(8192)
        self.assertTrue(reply, 'VSD closed the connection')
        return json.loads(reply)['RET']

    def change(self, new, current='first-1'):
        return self.ask('SET_PASSWORD', {'current_pw': current, 'new_pw': new})

    def assertPassword(self, value):
        self.assertEqual(stored(), value)
        self.assertEqual(crypt.crypt(value, account('user')), account('user'), 'account password differs')

    def assertPasswordKept(self, before):
        self.assertEqual((PASSWD.read_bytes(), account('user'), account('root')), before)
        self.assertFalse(NEXT_PASSWD.exists(), 'left the unfinished password file')

    # 설정 저장

    def test_config_is_saved(self):
        self.assertEqual(self.ask('SET_CONFIG', {'GROUP': {'a': 9}}), OK)
        self.assertEqual(json.loads(CONFIG.read_text()), {'KEEP': 1, 'GROUP': {'a': 9, 'b': 2}})

    def test_config_locked(self):
        before = CONFIG.read_bytes()
        self.wait_ready()
        CONFIG_LOCK.touch()
        self.assertEqual(self.ask('SET_CONFIG', {'KEEP': 2}), WRITE_FAIL)
        self.assertEqual(CONFIG.read_bytes(), before)
        self.assertTrue(CONFIG_LOCK.exists(), 'removed a lock it does not own')

    def test_config_last_try(self):
        self.wait_ready()
        CONFIG_LOCK.touch()
        self.unlock_at = (4, CONFIG_LOCK)
        self.assertEqual(self.ask('SET_CONFIG', {'KEEP': 2}), OK)
        self.assertEqual(self.locked, 4)
        self.assertEqual(json.loads(CONFIG.read_text())['KEEP'], 2)

    def test_config_unreadable(self):
        for text in ('{"KEEP": 1, "GROUP": {"a"', '', '[1, 2]'):
            with self.subTest(text=text):
                CONFIG.write_text(text)
                self.assertEqual(self.ask('SET_CONFIG', {'KEEP': 2}), READ_FAIL)
                self.assertEqual(CONFIG.read_text(), text)
                self.assertFalse(CONFIG_LOCK.exists(), 'lock left behind')

    def test_config_missing(self):
        CONFIG.unlink()
        self.assertEqual(self.ask('SET_CONFIG', {'KEEP': 2}), NOT_FOUND)
        self.assertFalse(CONFIG.exists())

    def test_config_write_error(self):
        self.stop()
        self.start(limit=True)
        self.assertEqual(self.ask('SET_CONFIG', {'KEEP': 2}), WRITE_FAIL)

    # 비밀번호

    def wait_ready(self):
        # 시작할 때 잠금 파일을 지우므로, 요청을 받기 시작한 뒤에 만들어야 한다.
        self.assertEqual(self.ask('GET_CONFIG', {}), OK)

    def test_password_changes_both(self):
        self.assertEqual(self.change('second-2'), OK)
        self.assertPassword('second-2')
        self.assertEqual(self.ask('INIT_PASSWORD', {}), OK)
        self.assertPassword('user')

    def test_password_wrong_current(self):
        self.assertEqual(self.change('second-2', current='other'), WRONG_PASSWORD)
        self.assertPassword('first-1')

    def test_start_clears_old_locks(self):
        # 저장하다 죽은 vsd 의 잠금이 남아 있어도 다시 시작하면 저장할 수 있다.
        self.stop()
        CONFIG_LOCK.touch()
        PASSWD_LOCK.touch()
        self.start()
        self.assertEqual(self.ask('SET_CONFIG', {'KEEP': 2}), OK)
        self.assertEqual(self.change('second-2'), OK)
        self.assertPassword('second-2')
        self.assertEqual(self.locked, 0)

    def test_password_locked(self):
        self.wait_ready()
        PASSWD_LOCK.touch()
        for name, data in (('SET_PASSWORD', {'current_pw': 'first-1', 'new_pw': 'second-2'}),
                           ('INIT_PASSWORD', {})):
            with self.subTest(name=name):
                self.assertEqual(self.ask(name, data), WRITE_FAIL)
                self.assertPassword('first-1')

    def test_password_last_try(self):
        self.wait_ready()
        for number, (name, data, expected) in enumerate((
                ('SET_PASSWORD', {'current_pw': 'first-1', 'new_pw': 'second-2'}, 'second-2'),
                ('INIT_PASSWORD', {}, 'user')), 1):
            with self.subTest(name=name):
                PASSWD_LOCK.touch()
                self.unlock_at = (4 * number, PASSWD_LOCK)
                self.assertEqual(self.ask(name, data), OK)
                self.assertEqual(self.locked, 4 * number)
                self.assertPassword(expected)

    def test_password_is_not_a_command(self):
        for new in ('x;touch /tmp/executed', 'x$(touch /tmp/executed)', 'x`touch /tmp/executed`',
                    'x|touch /tmp/executed', 'x&touch /tmp/executed', 'x>/tmp/executed', "a'b\"c", 'a  b ',
                    'a\\tb\\', '$HOME', '-n', 'a:b', '#a*?~', '비밀-9', 'z' * 255):
            with self.subTest(new=new):
                if MARK.exists():
                    MARK.unlink()
                self.assertEqual(self.change(new, stored()), OK)
                self.assertFalse(MARK.exists(), 'part of the password ran as a command')
                self.assertPassword(new)

    def test_password_command_fails(self):
        # 계정을 못 바꾸면 비밀번호 파일도 그대로 두고 실패로 답한다. 이유는 로그에 남는다.
        self.stop()
        self.start(preload=build('slow', SLOW_POPEN))
        before = PASSWD.read_bytes(), account('user'), account('root')
        hidden = CHPASSWD.rename('/tmp/chpasswd')
        self.addCleanup(lambda: hidden.exists() and hidden.replace(CHPASSWD))
        self.assertEqual(self.change('second-2'), WRITE_FAIL)
        self.assertPasswordKept(before)
        self.assertEqual(self.ask('INIT_PASSWORD', {}), WRITE_FAIL)
        self.assertPasswordKept(before)
        hidden.replace(CHPASSWD)
        self.assertEqual(self.change('second-2'), OK)
        self.assertPassword('second-2')
        self.stop()
        self.assertIn(b'failed to change the account passwd', self.output)

    def test_password_file_write_error(self):
        # 저장 공간이 찬 경우와, 파일만 덜 써진 경우.
        original = PASSWD.read_bytes()
        for name, options in (('full', {'limit': True}), ('short', {'preload': build('short', SHORT_FWRITE)})):
            with self.subTest(name=name):
                PASSWD.write_bytes(original)
                self.stop()
                self.start(**options)
                before = PASSWD.read_bytes(), account('user'), account('root')
                self.assertEqual(self.change('second-2'), WRITE_FAIL)
                self.assertPasswordKept(before)
                self.assertEqual(self.ask('INIT_PASSWORD', {}), WRITE_FAIL)
                self.assertPasswordKept(before)
        self.stop()
        self.start()
        self.assertEqual(self.change('second-2'), OK)
        self.assertPassword('second-2')

    def test_password_file_cannot_be_replaced(self):
        PASSWD.unlink()
        PASSWD.mkdir()
        self.addCleanup(lambda: PASSWD.is_dir() and PASSWD.rmdir())
        self.assertEqual(self.ask('INIT_PASSWORD', {}), WRITE_FAIL)
        self.assertFalse(NEXT_PASSWD.exists(), 'left the unfinished password file')
        PASSWD.rmdir()

    def test_password_file_unreadable(self):
        # 전에 쓰지 못해 0바이트로 남은 파일은 초기화로 고칠 수 있다. 파일이 없으면 만들지 않는다.
        PASSWD.write_bytes(b'')
        self.assertEqual(self.change('second-2'), WRONG_PASSWORD)
        self.assertEqual(PASSWD.read_bytes(), b'')
        self.assertEqual(self.ask('INIT_PASSWORD', {}), OK)
        self.assertPassword('user')
        PASSWD.unlink()
        self.assertEqual(self.change('second-2', current='user'), WRONG_PASSWORD)
        self.assertEqual(self.ask('INIT_PASSWORD', {}), WRONG_PASSWORD)
        self.assertFalse(PASSWD.exists())

    def test_password_cut_by_new_file_write(self):
        # 라이브러리가 없던 파일에 바로 쓰면 덜 써지는 비밀번호도 저장된다.
        probe = Path('/tmp/probe')
        self.addCleanup(probe.unlink)
        for number in range(1000):
            if probe.exists():
                probe.unlink()
            new = f'pass-{number}'
            self.assertEqual(lib.encrypt_change_passwd(bytes(probe), b'', new.encode()), 0)
            if probe.stat().st_size == 0 or stored(probe) != new:
                break
        else:
            self.fail('no password is cut')
        self.assertEqual(self.change(new), OK)
        self.assertPassword(new)

    def test_password_leftover_file(self):
        # 바꾸는 중에 전원이 끊겨 남은 파일이 있어도 바꿀 수 있다.
        NEXT_PASSWD.write_bytes(b'left over')
        self.assertEqual(self.change('second-2'), OK)
        self.assertPassword('second-2')
        self.assertFalse(NEXT_PASSWD.exists())

    def test_password_with_period_in_use(self):
        # 전에 마침표가 든 비밀번호로 바꾼 장비는 첫 마침표 앞까지만 저장돼 있다.
        for used, saved, current in (('ab.cd', 'ab', 'ab.cd'), ('ab.cd', 'ab', 'ab'), ('.ab', '', '.ab')):
            with self.subTest(used=used, current=current):
                self.assertEqual(lib.encrypt_change_passwd(bytes(PASSWD), stored().encode(), used.encode()), 0)
                self.assertEqual(stored(), saved)
                for wrong in ('a', 'abcd', 'a.b'):
                    self.assertEqual(self.change('second-2', current=wrong), WRONG_PASSWORD, wrong)
                self.assertEqual(self.change('second-2', current=current), OK)
                self.assertPassword('second-2')

    def test_password_refused(self):
        for new in ('', 'ab.cd', '.ab', 'ab.', '.', 'a\nroot:changed', 'a\rb', 'a\tb', 'a\x7fb', 'a\0b', 'z' * 256, 'z' * 2000):
            with self.subTest(new=new[:20], length=len(new)):
                before = stored(), account('user'), account('root')
                code = self.change(new, before[0])
                self.assertEqual((stored(), account('user'), account('root')), before)
                self.assertEqual(code, INVALID)
        self.assertEqual(self.ask('SET_PASSWORD', {'current_pw': stored()}), INVALID)


unittest.main(verbosity=2)
PY
