"""cis.sh start 의 WLAN 미검출 분기를 명령 대역으로 실행해 재부팅 횟수 제한을 검사한다."""
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "dist/pim/opt/cis/bin/cis.sh"
LOGGED = ("reboot", "cism", "wifim", "disco_react", "longrun", "adab", "dbmon",
          "automnt.sh", "init_daughter_gpio.sh")


class WlanRebootLimitTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.marker = self.root / "manual-upgrade.sha256"
        self.count = self.root / "state/wlan_reboots"
        self.log = self.root / "log"
        text = SCRIPT.read_text()
        for old, new in (("/opt/cis/bin/", f"{self.bin}/"),
                         ("/opt/pim/etc/manual-upgrade.sha256", str(self.marker)),
                         ("/var/lib/pim-cis/wlan_reboots", str(self.count)),
                         ("/var/run/sea", str(self.root / "sea"))):
            self.assertIn(old, text)
            text = text.replace(old, new)
        self.script = self.root / "cis.sh"
        self.script.write_text(text)
        stubs = {
            "python3": 'case "$2" in dev_wlan) echo wlp1s0 ;; daughterboard_type) echo none ;; esac',
            "iw": '[[ $WLAN == 1 ]] && printf "\\tInterface wlp1s0\\n"; exit 0',
            "sleep": "exit 0",
        }
        for name in LOGGED:
            stubs[name] = f'echo "{name} $*" >> "{self.log}"'
        for name, body in stubs.items():
            path = self.bin / name
            path.write_text("#!/bin/bash\n" + body + "\n")
            path.chmod(0o700)

    def start(self, wlan=False):
        self.log.write_text("")
        proc = subprocess.run(
            ["/bin/bash", str(self.script), "start"], capture_output=True, text=True,
            timeout=30, env={"PATH": f"{self.bin}:/usr/bin:/bin", "WLAN": "1" if wlan else "0"},
        )
        calls = [line.split()[0] for line in self.log.read_text().splitlines()]
        return proc, calls

    def test_marker_reboots_up_to_limit_then_stops(self):
        self.marker.touch()
        for expected in (1, 2, 3):
            proc, calls = self.start()
            self.assertEqual(calls.count("reboot"), 1, proc.stderr)
            self.assertEqual(self.count.read_text().strip(), str(expected))
            self.assertIn(f"reboot {expected} of 3", proc.stderr)
        proc, calls = self.start()
        self.assertEqual(proc.returncode, 1)
        self.assertNotIn("reboot", calls)
        self.assertNotIn("cism", calls)
        self.assertIn("reboot limit reached", proc.stderr)
        self.assertEqual(self.count.read_text().strip(), "3")

    def test_wlan_found_clears_count_and_starts_services(self):
        self.marker.touch()
        self.count.parent.mkdir()
        self.count.write_text("2\n")
        proc, calls = self.start(wlan=True)
        self.assertFalse(self.count.exists())
        self.assertNotIn("reboot", calls)
        for name in ("cism", "wifim", "disco_react", "longrun"):
            self.assertIn(name, calls, proc.stderr)

    def test_without_marker_reboots_without_count(self):
        proc, calls = self.start()
        self.assertEqual(calls.count("reboot"), 1, proc.stderr)
        self.assertFalse(self.count.exists())

    def test_unsaved_count_refuses_reboot(self):
        self.marker.touch()
        self.count.parent.write_text("not a directory\n")
        proc, calls = self.start()
        self.assertEqual(proc.returncode, 1)
        self.assertNotIn("reboot", calls)

    def test_invalid_count_refuses_reboot(self):
        self.marker.touch()
        self.count.parent.mkdir()
        for value in ("x\n", "1234\n", "\n", "-1\n"):
            self.count.write_text(value)
            proc, calls = self.start()
            self.assertEqual(proc.returncode, 1, value)
            self.assertNotIn("reboot", calls, value)

    def test_leading_zero_count_is_decimal(self):
        self.marker.touch()
        self.count.parent.mkdir()
        self.count.write_text("02\n")
        proc, calls = self.start()
        self.assertEqual(calls.count("reboot"), 1, proc.stderr)
        self.assertEqual(self.count.read_text().strip(), "3")


if __name__ == "__main__":
    unittest.main()
