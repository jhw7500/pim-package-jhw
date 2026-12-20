"""실제 fwdriver의 수동 업그레이드 인자와 종료값을 설치 대역으로 검사한다."""
from pathlib import Path
import subprocess
import tempfile
import unittest


DRIVER = Path(__file__).resolve().parents[2] / "dist/pim/opt/cis/bin/fwdriver"


class FirmwareUpgradeTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.calls = self.root / "calls"
        stub = self.root / "python3"
        stub.write_text(
            '#!/bin/bash\n'
            '[[ $# == 2 && $1 == /opt/cis/bin/auto_fwupgrade.py ]] || exit 99\n'
            'printf "%s" "$2" > calls\n'
            'exit "$RESULT"\n'
        )
        stub.chmod(0o700)

    def upgrade(self, *args, result=0):
        return subprocess.run(
            ["/bin/bash", str(DRIVER), "upgrade", *args],
            cwd=self.root, capture_output=True, text=True, timeout=5,
            env={"PATH": str(self.root), "RESULT": str(result)},
        )

    def test_file_argument_and_status(self):
        for ext, result in (("deb", 7), ("zip", 0), ("tar", 16)):
            name = f"a b'c.{ext}"
            (self.root / name).touch()
            proc = self.upgrade(name, result=result)
            self.assertEqual(proc.returncode, result, proc.stderr)
            self.assertEqual(self.calls.read_text(), name)
            self.assertEqual("ERROR:upgrade fail" in proc.stdout.splitlines(), bool(result))

    def test_invalid_input_does_not_start_installer(self):
        (self.root / "image.deb").touch()
        (self.root / "other.txt").touch()
        (self.root / "link.deb").symlink_to("image.deb")
        for args in ((), ("",), ("missing.deb",), ("image.deb", "extra"),
                     ("other.txt",), ("link.deb",), ("--boot",)):
            with self.subTest(args=args):
                self.assertNotEqual(self.upgrade(*args).returncode, 0)
                self.assertFalse(self.calls.exists())

    def test_directory_setup(self):
        folder = self.root / "firmware package"
        folder.mkdir()
        setup = folder / "setup.sh"
        setup.write_text("#!/bin/bash\nexit 12\n")
        self.assertEqual(self.upgrade(folder).returncode, 1)
        setup.chmod(0o700)
        self.assertEqual(self.upgrade(folder).returncode, 12)
        setup.rename(folder / "other")
        setup.symlink_to("other")
        self.assertEqual(self.upgrade(folder).returncode, 1)
        self.assertFalse(self.calls.exists())


if __name__ == "__main__":
    unittest.main()
