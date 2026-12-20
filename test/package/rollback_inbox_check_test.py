"""wdt4 복구 DEB 의 대기 업데이트 검사(INBOX_CHECK)를 임시 디렉터리에서 실행해 검사한다."""
import ast
from pathlib import Path
import subprocess
import tempfile
import unittest


BUILDER = Path(__file__).resolve().parents[2] / "tools/manual-upgrade/build_rollback.py"


def inbox_check():
    tree = ast.parse(BUILDER.read_text())
    for node in tree.body:
        if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") == "INBOX_CHECK":
            return ast.literal_eval(node.value)
    raise AssertionError("INBOX_CHECK not found")


class RollbackInboxCheckTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.inbox = self.root / "fwupgrade"
        self.inbox.mkdir()
        check = inbox_check()
        self.assertIn("/root/fwupgrade", check)
        self.check = check.replace("/root/fwupgrade", str(self.inbox))

    def run_check(self):
        return subprocess.run(["/bin/bash", "-euc", self.check + "echo passed\n"],
                              capture_output=True, text=True, timeout=30)

    def assert_passes(self):
        proc = self.run_check()
        self.assertEqual((proc.returncode, proc.stdout.strip()), (0, "passed"), proc.stderr)

    def assert_blocks(self):
        proc = self.run_check()
        self.assertEqual(proc.returncode, 1)
        self.assertIn("Check pending firmware before restoring wdt4", proc.stderr)

    def test_installer_version_file_and_backups_pass(self):
        self.assert_passes()
        (self.inbox / "version.txt").write_text("PIM_DEB_FILE     : pim-mp-1.0.0.14+wdt4.deb\n")
        (self.inbox / "_backup_old.deb").write_text("old\n")
        (self.inbox / ".incomplete").mkdir()
        self.assert_passes()

    def test_missing_inbox_passes(self):
        self.inbox.rmdir()
        self.assert_passes()

    def test_other_entries_block(self):
        (self.inbox / "version.txt").write_text("x\n")
        for name in ("waiting.deb", "update.bin", "notes.txt"):
            path = self.inbox / name
            path.write_text("")
            self.assert_blocks()
            path.unlink()
        (self.inbox / "dir").mkdir()
        self.assert_blocks()

    def test_version_name_that_is_not_a_plain_file_blocks(self):
        target = self.root / "target.txt"
        target.write_text("x\n")
        link = self.inbox / "version.txt"
        link.symlink_to(target)
        self.assert_blocks()
        link.unlink()
        link.mkdir()
        self.assert_blocks()


if __name__ == "__main__":
    unittest.main()
