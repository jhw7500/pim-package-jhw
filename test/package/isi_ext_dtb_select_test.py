"""isi_ext_dtb_select.sh: postinst keeps the ISI-ext dtb only when imx8_isi_ext loads (#287)."""

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "dist/pim/opt/pim/bin/isi_ext_dtb_select.sh"
POSTINST = ROOT / "dist/pim/DEBIAN/postinst"

FAKE_TOOL = """#!/bin/bash
printf '%s %s\\n' "$(basename "$0")" "$*" >> "$CALL_LOG"
exit "${FAKE_RC:-0}"
"""


class IsiExtDtbSelectTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        base = Path(self.tmp.name)
        self.boot = base / "boot"
        self.boot.mkdir()
        (self.boot / "imx8mp-evk.dtb").write_bytes(b"isi-ext dtb")
        self.fallback = base / "builtin-isi.dtb"
        self.fallback.write_bytes(b"built-in isi dtb")
        self.sysmod = base / "sys-module-imx8_isi_ext"
        self.log = base / "calls.log"
        self.log.write_text("")
        self.tools = {}
        for name in ("insmod", "rmmod"):
            path = base / name
            path.write_text(FAKE_TOOL)
            path.chmod(0o755)
            self.tools[name] = path

    def tearDown(self):
        self.tmp.cleanup()

    def run_select(self, insmod_rc=0):
        env = dict(os.environ)
        env.update(
            ISI_EXT_KO="/opt/pim/driver/imx8_isi_ext.ko",
            ISI_EXT_FALLBACK_DTB=str(self.fallback),
            ISI_EXT_SYSFS_MODULE=str(self.sysmod),
            ISI_EXT_INSMOD=str(self.tools["insmod"]),
            ISI_EXT_RMMOD=str(self.tools["rmmod"]),
            CALL_LOG=str(self.log),
        )
        if insmod_rc:
            # Only insmod reads FAKE_RC; rmmod is never reached on this path.
            env["FAKE_RC"] = str(insmod_rc)
        return subprocess.run(
            ["bash", str(SCRIPT), str(self.boot)],
            env=env, capture_output=True, text=True, check=False,
        )

    def boot_dtb(self):
        return (self.boot / "imx8mp-evk.dtb").read_bytes()

    def test_load_failure_installs_builtin_isi_dtb(self):
        result = self.run_select(insmod_rc=1)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.boot_dtb(), b"built-in isi dtb")
        self.assertEqual(self.log.read_text(), "insmod /opt/pim/driver/imx8_isi_ext.ko\n")
        self.assertIn("load test failed", result.stderr)

    def test_load_success_keeps_isi_ext_dtb_and_unloads(self):
        result = self.run_select()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.boot_dtb(), b"isi-ext dtb")
        self.assertEqual(
            self.log.read_text(),
            "insmod /opt/pim/driver/imx8_isi_ext.ko\nrmmod imx8_isi_ext\n",
        )

    def test_already_loaded_module_is_left_alone(self):
        self.sysmod.mkdir()
        result = self.run_select(insmod_rc=1)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.boot_dtb(), b"isi-ext dtb")
        self.assertEqual(self.log.read_text(), "")

    def test_missing_fallback_reports_failure(self):
        self.fallback.unlink()
        result = self.run_select(insmod_rc=1)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.boot_dtb(), b"isi-ext dtb")

    def test_postinst_runs_selection_after_copying_dtbs(self):
        text = POSTINST.read_text()
        copy = text.index("cp /opt/pim/boot/imx8mp*.dtb /root/boot/")
        select = text.index("bash /opt/pim/bin/isi_ext_dtb_select.sh /root/boot")
        umount = text.index("umount /root/boot", copy)
        self.assertLess(copy, select)
        self.assertLess(select, umount)


if __name__ == "__main__":
    unittest.main()
