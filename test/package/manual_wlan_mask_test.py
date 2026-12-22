"""Manual-profile WLAN mask regression tests with temporary files."""

import configparser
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
REGENERATED = GENERATED.replace(b"open-fixture", b"new-fixture")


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

    def apply(self, chmask, mask, during_update=None):
        """during_update runs after each read of the config, before it is replaced."""
        render = self.helper.render_config

        def interrupted_render(*args):
            result = render(*args)
            if during_update:
                during_update()
            return result

        self.edgeconf.write_text(json.dumps({
            "NETWORK": {"WLAN0": {"chmask": chmask, "mask_freq": mask}}
        }), encoding="utf-8")
        return self.run_helper(self.edgeconf, interrupted_render)

    def run_helper(self, edgeconf, render=None):
        resolver = SimpleNamespace(get_global_conf=lambda: str(edgeconf))
        with patch.multiple(self.helper, MARKER=self.marker, NETPLAN_CONFIG=self.config,
                            render_config=render or self.helper.render_config):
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

    @unittest.skipUnless(shutil.which("jq"), "jq is not installed")
    def test_mask_is_applied_after_damaged_edgeconf_is_recovered(self):
        shared = self.config.parent / "shared_v"
        (shared / "backup").mkdir(parents=True)
        edgeconf = shared / "edgeconf_pim.json"
        good = json.dumps({
            "VHL_CAM": {"fixture": 1},
            "NETWORK": {"WLAN0": {"chmask": True, "mask_freq": [5745]}},
        })
        (shared / "ord_vcm_conf.json").write_text('{"VCM": {"a": 1}, "ORD": {"a": 1}}')
        guard = (ROOT / "dist/pim/opt/pim/bin/config_guard.sh").read_text()
        guard = guard.replace("/root/shared_v", str(shared)).replace("logger -p", "true -p")
        for name, damaged in (("torn", good[:40]), ("empty", ""), ("missing", None)):
            with self.subTest(edgeconf=name):
                self.config.write_bytes(GENERATED)
                (shared / "backup/edgeconf_pim.json.bak").write_text(good)
                edgeconf.unlink(missing_ok=True)
                if damaged is not None:
                    edgeconf.write_text(damaged)
                subprocess.run(["bash", "-c", guard, "config_guard.sh"],
                               check=True, capture_output=True, timeout=30)
                self.assertEqual(self.run_helper(edgeconf), (0, ""))
                self.assertEqual(self.config.read_bytes().count(b"scan_freq=5745\n"), 3)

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

    def regenerate(self, content=REGENERATED):
        """Replace the config with a new file, as Netplan does."""
        fresh = self.config.with_name("fresh.conf")
        fresh.write_bytes(content)
        fresh.chmod(0o600)
        self.config.unlink()
        fresh.rename(self.config)

    def assert_regenerated_config_is_masked(self, result):
        updated = self.config.read_bytes()
        self.assertIn(b"new-fixture", updated)
        self.assertNotIn(b"open-fixture", updated)
        self.assertEqual(updated.count(b"scan_freq=5745\n"), 3)
        self.assertEqual(result, (0, ""))
        self.assertEqual(list(self.config.parent.glob(".pim-wlan-mask-*")), [])

    def test_in_place_change_with_same_timestamp_is_not_overwritten(self):
        for _ in range(100):
            self.config.write_bytes(GENERATED)
            before = self.config.stat()
            stamps = []

            def rewrite():
                if not stamps:
                    self.config.write_bytes(REGENERATED)
                    stamps.append(self.config.stat())

            self.assert_regenerated_config_is_masked(self.apply(True, [5745], rewrite))
            self.assertEqual(stamps[0].st_ino, before.st_ino)
            if stamps[0].st_ctime_ns == before.st_ctime_ns:
                return
        self.skipTest("this filesystem never repeated a ctime")

    def test_config_replaced_during_update_is_read_again(self):
        changes = [self.regenerate]
        self.assert_regenerated_config_is_masked(
            self.apply(True, [5745], lambda: changes and changes.pop()()))

    def test_config_missing_during_regeneration_is_retried(self):
        changes = [self.config.unlink]

        def finish_regeneration(_seconds):
            self.config.write_bytes(REGENERATED)
            self.config.chmod(0o600)

        with patch("time.sleep", side_effect=finish_regeneration):
            result = self.apply(True, [5745], lambda: changes and changes.pop()())
        self.assertEqual(result, (0, ""))
        self.assert_regenerated_config_is_masked(result)

    def test_config_that_keeps_changing_is_left_as_generated(self):
        versions = []

        def rewrite():
            versions.append(GENERATED + b"# revision %d\n" % len(versions))
            self.regenerate(versions[-1])

        rc, message = self.apply(True, [5745], rewrite)
        self.assertEqual(self.config.read_bytes(), versions[-1])
        self.assertEqual(rc, 1)
        self.assertIn("changed during update", message)
        self.assertGreater(len(versions), 1)
        self.assertEqual(list(self.config.parent.glob(".pim-wlan-mask-*")), [])

    @unittest.skipUnless(shutil.which("netplan"), "netplan is not installed")
    def test_netplan_regeneration_during_update_is_read_again(self):
        root = self.config.parent / "root"
        source = root / "etc/netplan/test.yaml"
        source.parent.mkdir(parents=True)

        def generate(ssid):
            source.write_text(
                "network:\n  version: 2\n  renderer: networkd\n  wifis:\n"
                "    wlp1s0:\n      access-points:\n        " + ssid + ": {}\n")
            source.chmod(0o600)
            subprocess.run(["netplan", "generate", "--root-dir", str(root)],
                           check=True, capture_output=True, timeout=30)

        generate("old-fixture")
        self.config = root / "run/netplan/wpa-wlp1s0.conf"
        changes = ["new-fixture"]
        result = self.apply(True, [5745], lambda: changes and generate(changes.pop()))
        updated = self.config.read_bytes()
        self.assertIn(b'"new-fixture"', updated)
        self.assertNotIn(b"old-fixture", updated)
        self.assertEqual(updated.count(b"scan_freq=5745\n"), 1)
        self.assertEqual(result, (0, ""))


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
            drop_in = configparser.ConfigParser()
            drop_in.optionxform = str
            drop_in.read_string((payload / DROP_IN).read_text())
            self.assertEqual({name: dict(drop_in[name]) for name in drop_in.sections()}, {
                # The manual installer does not enable the recovery service, so ordering alone is not enough.
                "Unit": {"Wants": "pim-config-guard.service", "After": "pim-config-guard.service"},
                "Service": {"ExecStartPre": "/usr/bin/python3 -B /" + HELPER},
            })
            manifest = payload / "opt/pim/etc/manual-upgrade.sha256"
            digested = {line.split()[1] for line in manifest.read_text().splitlines()}
            self.assertTrue({HELPER, DROP_IN}.issubset(digested))
            self.run_command(["sha256sum", "-c", str(manifest)], payload)


if __name__ == "__main__":
    unittest.main()
