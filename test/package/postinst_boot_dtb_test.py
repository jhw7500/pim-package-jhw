"""postinst boot dtb update and the packaged dtb set (#278).

The postinst block is cut out of the real file and run with mount, cp, umount, logger and
bash replaced by shell functions that only record their arguments, so the test exercises the
shipped shell text without touching a boot partition.
"""

import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
POSTINST = ROOT / "dist/pim/DEBIAN/postinst"
BOOT = ROOT / "dist/pim/opt/pim/boot"
MANIFEST = ROOT / ".github/binary-manifest.json"

BLOCK_START = '  echo "update dtb"\n'
BLOCK_END = '  echo "set id, passwd"\n'

HARNESS = r"""
KEY=PKG
tag=postinst
record() { printf '%s\n' "$*" >> "$CALL_LOG"; }
mount() { record "mount $*"; return "${MOUNT_RC:-0}"; }
cp() { record "cp $*"; }
umount() { record "umount $*"; }
logger() { record "logger $*"; }
bash() { record "bash $*"; return "${SELECT_RC:-0}"; }
"""

REMOVED = (
    "imx8mp-evk-12m.dtb",
    "imx8mp-evk-16m.dtb",
    "imx8mp-evk-18m.dtb",
    "imx8mp-evk-spdif-lb.dtb",
    "imx8mp-evk-pre-iim42652.dtb",
)


def update_dtb_block():
    text = POSTINST.read_text()
    start = text.index(BLOCK_START)
    end = text.index(BLOCK_END, start)
    return text[start:end]


class PostinstBootDtbTest(unittest.TestCase):
    def run_block(self, mount_rc=0, select_rc=0):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "calls.log"
            log.write_text("")
            script = Path(tmp) / "block.sh"
            script.write_text(HARNESS + update_dtb_block())
            env = dict(os.environ, CALL_LOG=str(log),
                       MOUNT_RC=str(mount_rc), SELECT_RC=str(select_rc))
            result = subprocess.run(["/bin/bash", str(script)], env=env,
                                    capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            return log.read_text().splitlines()

    def test_mount_failure_skips_copy_and_logs(self):
        calls = self.run_block(mount_rc=32)
        self.assertEqual(calls[0], "mount /dev/mmcblk2p1 /root/boot")
        self.assertEqual(len(calls), 2, calls)
        self.assertTrue(calls[1].startswith("logger -s -p local0.err "), calls)
        self.assertIn("mount /dev/mmcblk2p1 /root/boot failed", calls[1])
        for call in calls:
            self.assertFalse(call.startswith(("cp ", "bash ", "umount ")), calls)

    def test_mount_success_copies_selects_and_unmounts(self):
        calls = self.run_block()
        self.assertEqual(calls, [
            "mount /dev/mmcblk2p1 /root/boot",
            "cp /opt/pim/boot/imx8mp*.dtb /root/boot/",
            "bash /opt/pim/bin/isi_ext_dtb_select.sh /root/boot",
            "umount /root/boot",
        ])

    def test_select_failure_still_unmounts(self):
        calls = self.run_block(select_rc=1)
        self.assertEqual(calls[-1], "umount /root/boot")
        self.assertTrue(any("isi_ext_dtb_select.sh failed" in c for c in calls if c.startswith("logger ")),
                        calls)

    def test_package_ships_default_and_builtin_isi_dtb_only(self):
        top = sorted(p.name for p in BOOT.glob("*.dtb"))
        self.assertEqual(top, ["imx8mp-evk.dtb"])
        self.assertTrue((BOOT / "builtin-isi" / "imx8mp-evk.dtb").is_file())
        for name in REMOVED:
            self.assertFalse((BOOT / name).exists(), name)

    def test_manifest_boot_entries_match_package(self):
        manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
        boot = sorted(e["path"] for e in manifest["binaries"]
                      if e["path"].startswith("dist/pim/opt/pim/boot/"))
        self.assertEqual(boot, [
            "dist/pim/opt/pim/boot/builtin-isi/imx8mp-evk.dtb",
            "dist/pim/opt/pim/boot/imx8mp-evk.dtb",
        ])


if __name__ == "__main__":
    unittest.main()
