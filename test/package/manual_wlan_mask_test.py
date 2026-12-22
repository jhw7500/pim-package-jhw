"""Manual-profile WLAN mask regression tests with temporary files."""

import importlib.util
import io
import json
from contextlib import redirect_stderr
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]
PROFILE = ROOT / "tools/manual-upgrade"
HELPER = "opt/cis/bin/apply_wlan_channel_mask.py"
DROP_IN = (
    "lib/systemd/system/netplan-wpa-wlp1s0.service.d/50-pim-channel-mask.conf"
)
GENERATED = (
    b"ctrl_interface=/run/wpa_supplicant\n"
    b"network={\n\tssid=\"psk-fixture\"\n\tpsk=\"test-password\"\n"
    b"\tkey_mgmt=WPA-PSK\n\tfreq_list=5745 5765 5785\n}\n"
    b"network={\n\tssid=\"eap-fixture\"\n\tkey_mgmt=WPA-EAP\n\teap=PEAP\n"
    b"\tidentity=\"test-user\"\n\tpassword=\"test-password\"\n}\n"
    b"network={\n\tssid=\"open-fixture\"\n\tkey_mgmt=NONE\n}\n"
)


class ManualWlanMaskTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location(
            "manual_wlan_mask", PROFILE / Path(HELPER).name
        )
        cls.helper = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.helper)

    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        path = Path(workspace.name)
        self.marker = path / "manual-upgrade.sha256"
        self.config = path / "wpa-wlp1s0.conf"
        self.edgeconf = path / "edgeconf.json"
        self.config.write_bytes(GENERATED)
        self.config.chmod(0o600)
        self.marker.touch()

    def apply(self, chmask, mask):
        self.edgeconf.write_text(json.dumps({
            "NETWORK": {"WLAN0": {"chmask": chmask, "mask_freq": mask}}
        }), encoding="utf-8")
        resolver = SimpleNamespace(get_global_conf=lambda: str(self.edgeconf))
        with patch.multiple(self.helper, MARKER=self.marker, NETPLAN_CONFIG=self.config):
            with patch.dict(sys.modules, {"getconfval": resolver}):
                with redirect_stderr(io.StringIO()) as messages:
                    result = self.helper.main()
        return result, messages.getvalue()

    def test_mask_is_loaded_by_each_ap_and_is_idempotent(self):
        self.assertEqual(self.apply(True, [5745, "5765"])[0], 0)
        updated = self.config.read_bytes()
        self.assertEqual(updated.count(b"scan_freq=5745 5765\n"), 3)
        self.assertEqual(updated.count(b"\nfreq_list=5745 5765\n"), 1)
        for field in (b'psk="test-password"', b'identity="test-user"',
                      b'password="test-password"', b'key_mgmt=NONE',
                      b'\tfreq_list=5745 5765 5785\n'):
            self.assertIn(field, updated)
        self.assertEqual(stat.S_IMODE(self.config.stat().st_mode), 0o600)
        first_inode = self.config.stat().st_ino
        self.assertEqual(self.apply(True, [5745, "5765"])[0], 0)
        self.assertEqual(self.config.read_bytes(), updated)
        self.assertEqual(self.config.stat().st_ino, first_inode)
        self.assertEqual(self.apply(True, [5785])[0], 0)
        self.assertEqual(self.config.read_bytes().count(b"scan_freq=5785\n"), 3)
        self.assertNotIn(b"scan_freq=5745", self.config.read_bytes())
        self.assertEqual(self.apply(False, [5745, 5765])[0], 0)
        self.assertEqual(self.config.read_bytes(), GENERATED)

    def test_unmarked_profile_and_inactive_mask_leave_original_bytes(self):
        self.marker.unlink()
        self.assertEqual(self.apply(True, [5745])[0], 0)
        self.assertEqual(self.config.read_bytes(), GENERATED)
        self.marker.touch()
        self.assertEqual(self.apply(True, [])[0], 0)
        self.assertEqual(self.config.read_bytes(), GENERATED)

    def test_independent_scan_policy_is_preserved(self):
        for policy in (b"freq_list=5785\n" + GENERATED,
                       GENERATED + b"freq_list=5785\n",
                       GENERATED.replace(b'network={\n', b'network={\n\tscan_freq=5785\n', 1)):
            with self.subTest(policy=policy):
                self.config.write_bytes(policy)
                rc, message = self.apply(True, [5745])
                self.assertEqual(rc, 1)
                self.assertIn("scan settings", message)
                self.assertEqual(self.config.read_bytes(), policy)

    def test_invalid_frequency_keeps_file_unchanged(self):
        rc, message = self.apply(True, [5745, "5765\nnetwork={}"])
        self.assertEqual(rc, 1)
        self.assertIn("mask_freq", message)
        self.assertEqual(self.config.read_bytes(), GENERATED)

    def test_unsafe_generated_config_is_rejected(self):
        self.config.chmod(0o644)
        self.assertEqual(self.apply(True, [5745])[0], 1)
        self.assertEqual(self.config.read_bytes(), GENERATED)
        self.assertEqual(stat.S_IMODE(self.config.stat().st_mode), 0o644)
        other = self.config.with_name("other.conf")
        self.config.rename(other)
        self.config.symlink_to(other)
        self.assertEqual(self.apply(True, [5745])[0], 1)
        self.assertEqual(other.read_bytes(), GENERATED)


class ManualWlanPackageTest(unittest.TestCase):
    def run_command(self, command, cwd):
        result = subprocess.run(command, cwd=cwd, text=True, capture_output=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_manual_package_stages_hook_and_includes_it_in_digest(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            scripts = root / "tools/manual-upgrade"
            shutil.copytree(PROFILE, scripts)
            staging = root / "release/pim"
            control = staging / "DEBIAN/control"
            control.parent.mkdir(parents=True)
            control.parent.chmod(0o755)
            control.write_text(
                "Package: pim-mp\nVersion: 1.0.0.15\nArchitecture: all\n"
                "Maintainer: Test <test@example.invalid>\nDescription: fixture\n"
            )
            files = [
                "usr/local/bin/vsd", "opt/cis/bin/fwdriver", "opt/cis/bin/cis.sh",
                "opt/cis/bin/auto_fwupgrade.py", "opt/pim/bin/pim_update.sh",
            ]
            files.extend(p.lstrip("/") for p in (scripts / "conffiles").read_text().splitlines())
            for relpath in files:
                path = staging / relpath
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"fixture\n")
            (staging / "opt/pim/etc").mkdir()
            self.assertFalse((staging / HELPER).exists())
            self.assertFalse((staging / DROP_IN).exists())
            self.run_command(["dpkg-deb", "-b", str(staging), str(root / "ordinary.deb")], root)
            self.run_command(["dpkg-deb", "-x", str(root / "ordinary.deb"), str(root / "ordinary")], root)
            self.assertFalse((root / "ordinary" / DROP_IN).exists())
            self.assertFalse((root / "ordinary" / HELPER).exists())
            self.run_command(["bash", str(scripts / "build.sh")], root)
            deb = root / "release/pim-mp-1.0.0.15-manual.deb"
            payload = root / "manual"
            self.run_command(["dpkg-deb", "-x", str(deb), str(payload)], root)
            self.assertTrue((payload / HELPER).is_file())
            self.assertEqual(stat.S_IMODE((payload / HELPER).stat().st_mode), 0o755)
            self.assertEqual((payload / DROP_IN).read_text(),
                "[Service]\nExecStartPre=-/usr/bin/python3 -B /" + HELPER + "\n")
            manifest = payload / "opt/pim/etc/manual-upgrade.sha256"
            digested = {line.split()[1] for line in manifest.read_text().splitlines()}
            self.assertTrue({HELPER, DROP_IN}.issubset(digested))
            self.run_command(["sha256sum", "-c", str(manifest)], payload)


if __name__ == "__main__":
    unittest.main()
