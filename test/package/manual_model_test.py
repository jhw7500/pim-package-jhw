"""수동 업그레이드 설치기의 모델 확인과 cis 모델의 LED 제어 예외를 검사한다(#311).

preinst 와 postinst 는 실제 파일에서 장치 경로만 임시 폴더로 바꿔 실행한다. LED 줄의 기대값은 일반 설치기의
같은 분기를 실행한 결과이고, 모델 파일은 실제 init_model.sh 로 만든다.
"""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
DIST = ROOT / "dist/pim"
MANUAL = ROOT / "tools/manual-upgrade"
CHECKER = "opt/pim/bin/BG_Check_for_pim.sh"
CALL = "/opt/pim/bin/led_ctrl.sh"
CIS = ("cis-a2", "cis-a4", "cis-c2")
PIM = ("pim-a2", "pim-a4", "pim-c2", "pim-x2", "pim-x4")
VERSION = "1.0.0.14"


class ManualModelTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        for name in ("etc/cts", "opt/pim/bin", "bin"):
            (self.root / name).mkdir(parents=True)
        self.model = self.root / "etc/cts/model_info.json"
        self.checker = self.root / CHECKER
        self.packaged = (DIST / CHECKER).read_bytes()
        self.log = self.root / "actions"
        for name in ("change_line.sh", "add_line.sh"):
            path = self.root / "opt/pim/bin" / name
            path.write_text((DIST / "opt/pim/bin" / name).read_text().replace(
                "/opt/pim/bin/add_line.sh", str(self.root / "opt/pim/bin/add_line.sh")))
            path.chmod(0o700)
        stubs = {
            "systemctl": 'echo "$*" >> "$LOG"\n'
                         '[[ $1 == stop ]] && exit 0\n'
                         '[[ $3 == Result ]] && echo success || echo inactive',
            "pgrep": "exit 1",
            "sha256sum": "exit 0",
            "sync": "exit 0",
        }
        for name, body in stubs.items():
            path = self.root / "bin" / name
            path.write_text("#!/bin/bash\n" + body + "\n")
            path.chmod(0o700)

    def run_shell(self, text, *args):
        # LED 줄 자체도 /opt/pim/bin 으로 시작하므로 폴더 전체가 아니라 쓰는 파일만 바꾼다.
        for path in ("/etc/cts/", "/opt/pim/bin/change_line.sh", "/" + CHECKER):
            text = text.replace(path, str(self.root) + path)
        self.log.write_text("")
        env = dict(os.environ, LOG=str(self.log), DPKG_FORCE="confold",
                   PATH=f"{self.root / 'bin'}:{os.environ['PATH']}")
        return subprocess.run(["bash", "-s", "--", *args], input=text, env=env, text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    def set_model(self, model):
        result = self.run_shell((DIST / "opt/cis/bin/init_model.sh").read_text(), model)
        self.assertEqual(result.returncode, 0, result.stdout)

    def regular_result(self, model):
        text = (DIST / "DEBIAN/postinst").read_text()
        start = text.index('  if [[ "$model" == cis-* ]]; then\n    echo "sea_app is installed"')
        block = text[start:text.index("\n  fi\n", start) + len("\n  fi\n")]
        self.checker.write_bytes(self.packaged)
        result = self.run_shell(f"set -eu\nmodel={model}\n{block}")
        self.assertEqual(result.returncode, 0, result.stdout)
        return self.checker.read_bytes()

    def configure(self):
        return self.run_shell((MANUAL / "postinst").read_text(), "configure", VERSION)

    def test_led_line_matches_regular_installer(self):
        for model in CIS + PIM:
            with self.subTest(model=model):
                expected = self.regular_result(model)
                active = [line for line in expected.decode().splitlines() if line.strip().startswith(CALL)]
                self.assertEqual(len(active), 0 if model in CIS else 1)
                self.set_model(model)
                self.checker.write_bytes(self.packaged)
                # 설정이 중간에 끊기면 dpkg --configure 가 postinst 를 다시 돌린다.
                for _ in range(2):
                    result = self.configure()
                    self.assertEqual(result.returncode, 0, result.stdout)
                    self.assertEqual(self.checker.read_bytes(), expected)

    def test_known_models_reach_service_stop(self):
        for model in CIS + PIM:
            with self.subTest(model=model):
                self.set_model(model)
                result = self.run_shell((MANUAL / "preinst").read_text(), "upgrade", VERSION)
                self.assertEqual(result.returncode, 0, result.stdout)
                self.assertIn("stop cam-operate.service", self.log.read_text())

    def test_unknown_model_is_refused_before_any_service_action(self):
        cases = {"missing": None, "empty": "", "none": '{"model_name":"none"}',
                 "no name": '{"iot_app":"sea_app"}', "similar": '{"model_name":"cis-a2x"}'}
        for name, content in cases.items():
            with self.subTest(case=name):
                self.model.unlink(missing_ok=True)
                if content is not None:
                    self.model.write_text(content)
                result = self.run_shell((MANUAL / "preinst").read_text(), "upgrade", VERSION)
                self.assertEqual(result.returncode, 1, result.stdout)
                self.assertIn("model_info.json", result.stdout)
                self.assertEqual(self.log.read_text(), "")

    def test_configure_fails_when_the_led_call_stays(self):
        self.set_model("cis-a2")
        self.checker.write_bytes(self.packaged)
        (self.root / "opt/pim/bin/change_line.sh").write_text("#!/bin/bash\nexit 0\n")
        result = self.configure()
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("LED control is still enabled", result.stdout)

    def test_configure_fails_without_a_model(self):
        self.checker.write_bytes(self.packaged)
        result = self.configure()
        self.assertEqual(result.returncode, 1, result.stdout)
        self.assertIn("model_info.json", result.stdout)
        self.assertEqual(self.checker.read_bytes(), self.packaged)


if __name__ == "__main__":
    unittest.main()
