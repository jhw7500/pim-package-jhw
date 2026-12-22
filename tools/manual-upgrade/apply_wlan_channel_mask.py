#!/usr/bin/python3
"""Apply the manual-upgrade WLAN mask to Netplan's generated WPA config."""

import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
import time


MARKER = Path("/opt/pim/etc/manual-upgrade.sha256")
NETPLAN_CONFIG = Path("/run/netplan/wpa-wlp1s0.conf")
MASK_COMMENT = b"# PIM manual WLAN channel mask\n"
OWNED_SETTINGS = re.compile(
    b"^" + MASK_COMMENT + rb"freq_list=[0-9]+(?: [0-9]+)*\n"
    b"|^\t" + MASK_COMMENT + rb"\tscan_freq=[0-9]+(?: [0-9]+)*\n",
    re.MULTILINE,
)
NETWORK_BLOCK = re.compile(rb"(^network=\{\n)(.*?^\}$)", re.MULTILINE | re.DOTALL)
GLOBAL_FREQ_LIST = re.compile(rb"^[ \t]*freq_list[ \t]*=", re.MULTILINE)
SCAN_FREQ = re.compile(rb"^[ \t]*scan_freq[ \t]*=", re.MULTILINE)
ATTEMPTS = 5
RETRY_DELAY = 0.1


class ConfigChanged(ValueError):
    """Netplan rewrote the WPA config during the update."""


def read_mask():
    from getconfval import get_global_conf

    try:
        with open(get_global_conf(), encoding="utf-8") as config:
            wlan = json.load(config).get("NETWORK", {}).get("WLAN0", {})
        enabled = wlan.get("chmask")
        mask = wlan.get("mask_freq")
    except (AttributeError, ValueError) as error:
        raise ValueError("invalid edgeconf WLAN settings") from error

    if enabled not in (True, 1) or mask is None or mask == []:
        return b""
    if not isinstance(mask, list):
        raise ValueError("mask_freq must be a list of positive MHz values")

    frequencies = []
    for value in mask:
        if type(value) not in (int, str):
            raise ValueError("mask_freq contains an invalid MHz value")
        mhz = str(value)
        if re.fullmatch(r"[0-9]{1,10}", mhz) is None or not 0 < int(mhz) <= 2**31 - 1:
            raise ValueError("mask_freq contains an invalid MHz value")
        frequencies.append(mhz)
    return " ".join(frequencies).encode("ascii")


def render_config(original, frequencies):
    config = OWNED_SETTINGS.sub(b"", original)
    if not frequencies:
        return config, None
    if not NETWORK_BLOCK.search(config):
        return config, "Netplan WPA config has no network blocks"
    outside_networks = NETWORK_BLOCK.sub(b"", config)
    if GLOBAL_FREQ_LIST.search(outside_networks) or SCAN_FREQ.search(config):
        return config, "Netplan WPA config already has independent scan settings"

    per_network = b"\t" + MASK_COMMENT + b"\tscan_freq=" + frequencies + b"\n"
    config = NETWORK_BLOCK.sub(lambda block: block[1] + per_network + block[2], config)
    return MASK_COMMENT + b"freq_list=" + frequencies + b"\n" + config, None


def open_config(path):
    try:
        return os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb")
    except FileNotFoundError as error:
        raise ConfigChanged("Netplan WPA config is missing") from error


def replace_config(path, original_stat, original, content):
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=".pim-wlan-mask-", delete=False) as temp:
        pending = Path(temp.name)
        try:
            os.fchmod(temp.fileno(), 0o600)
            temp.write(content)
            temp.close()
            with open_config(path) as current:
                # ctime alone can repeat within one kernel tick, so compare the bytes too.
                current_stat = os.fstat(current.fileno())
                if (not os.path.samestat(original_stat, current_stat)
                        or original_stat.st_ctime_ns != current_stat.st_ctime_ns
                        or current.read() != original):
                    raise ConfigChanged("Netplan WPA config changed during update")
            pending.replace(path)
        finally:
            pending.unlink(missing_ok=True)


def update_config(path, frequencies):
    # Keep the original open so that a regenerated file cannot reuse its inode number.
    with open_config(path) as config:
        snapshot = os.fstat(config.fileno())
        if (not stat.S_ISREG(snapshot.st_mode) or snapshot.st_uid != os.geteuid()
                or stat.S_IMODE(snapshot.st_mode) != 0o600):
            raise ValueError("expected an owner-only Netplan WPA config")
        original = config.read()
        updated, warning = render_config(original, frequencies)
        if updated != original:
            replace_config(path, snapshot, original, updated)
    if warning:
        raise ValueError(warning)


def main():
    if not MARKER.is_file():
        return 0

    try:
        frequencies = read_mask()
        for remaining in reversed(range(ATTEMPTS)):
            try:
                update_config(NETPLAN_CONFIG, frequencies)
                break
            except ConfigChanged:
                if not remaining:
                    raise
                time.sleep(RETRY_DELAY)
    except (OSError, ValueError) as error:
        print("PIM WLAN channel mask: " + str(error), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
