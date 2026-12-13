#!/usr/bin/env python3
"""Exercise MAX9296 crop and LED migration through the packaged updater."""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
BASE = ROOT / "dist/pim/opt/pim/config/edgeconf_pim_base.json"
UPDATER = ROOT / "dist/pim/opt/pim/bin/update_edgeconf.sh"


sys.path.insert(0, str(ROOT / "dist/pim/opt/pim/bin"))
import camera_runtime_config  # noqa: E402


def migrate(document: dict) -> dict:
    with tempfile.TemporaryDirectory(prefix="max9296-config-migration.") as work:
        target = Path(work) / "edgeconf_pim.json"
        model_info = Path(work) / "model_info.json"
        target.write_text(json.dumps(document), encoding="utf-8")
        model_info.write_text(json.dumps({"model_name": "pim-test"}), encoding="utf-8")
        environment = os.environ.copy()
        environment["EDGE_CONF_FILE"] = str(target)
        environment["MODEL_INFO_FILE"] = str(model_info)
        result = subprocess.run(
            ["bash", str(UPDATER)],
            cwd=work,
            env=environment,
            capture_output=True,
            text=True,
        )
        assert result.returncode == 0, (
            "packaged edgeconf migration failed:\n"
            + result.stdout
            + result.stderr
        )
        return json.loads(target.read_text(encoding="utf-8"))


def controls(document: dict, bus: str, channel: str) -> tuple:
    camera = document["VHL_CAM"]
    return (
        camera[bus]["crop_enable"],
        camera[bus]["dz"],
        camera[bus][channel]["dz_x"],
        camera[bus][channel]["dz_y"],
    )


CAPTURE_KEYS = {"subsampling": 444, "g2d_crop": True, "direct_yuv": False}


def strip_capture_keys(document: dict) -> dict:
    for key in CAPTURE_KEYS:
        document["VHL_CAM"]["capture"].pop(key)
    document["VHL_CAM"].pop("g2d_crop")
    return document


def operator_edits(document: dict) -> dict:
    camera = document["VHL_CAM"]
    camera["fps"] = 7
    camera["vhl_name"] = "operator-name"
    camera["capture"]["enable"] = True
    camera["capture"]["quality"] = 60
    camera["capture"]["path"] = "/operator/capture"
    return document


def capture_keys(document: dict) -> dict:
    capture = document["VHL_CAM"]["capture"]
    found = {key: capture[key] for key in CAPTURE_KEYS}
    found["vhl_g2d_crop"] = document["VHL_CAM"]["g2d_crop"]
    return found


def check_capture_key_migration() -> None:
    defaults = {**CAPTURE_KEYS, "vhl_g2d_crop": True}
    base = json.loads(BASE.read_text(encoding="utf-8"))
    assert capture_keys(base) == defaults, "base does not carry the capture key defaults"

    # (a) 1.0.0.4 format: base without the four keys, other values edited.
    # The expectation is the same document migrated with the keys present,
    # so only the four keys may differ and nothing else may be touched.
    old = strip_capture_keys(operator_edits(json.loads(BASE.read_text(encoding="utf-8"))))
    migrated = migrate(old)
    assert capture_keys(migrated) == defaults, "1.0.0.4 document did not get the four defaults"
    expected = migrate(operator_edits(json.loads(BASE.read_text(encoding="utf-8"))))
    assert migrated == expected, "1.0.0.4 migration changed a value other than the four keys"
    assert migrated["VHL_CAM"]["fps"] == 7 and migrated["VHL_CAM"]["capture"]["quality"] == 60

    # (b) pre-0.6.3.3 format: VHL_CAM.capture is a bare boolean (the 0.6.3.3 base already has an object).
    legacy = strip_capture_keys(json.loads(BASE.read_text(encoding="utf-8")))
    legacy["VHL_CAM"]["capture"] = True
    migrated = migrate(legacy)
    assert capture_keys(migrated) == defaults, "bare-boolean capture document did not get the four defaults"
    assert migrated["VHL_CAM"]["capture"]["enable"] is True, "bare capture boolean was not kept as enable"

    # (c) operator-set values survive, including explicit false.
    chosen = json.loads(BASE.read_text(encoding="utf-8"))
    chosen["VHL_CAM"]["capture"].update(subsampling=420, g2d_crop=False, direct_yuv=True)
    chosen["VHL_CAM"]["g2d_crop"] = False
    preserved = migrate(chosen)
    assert capture_keys(preserved) == {
        "subsampling": 420, "g2d_crop": False, "direct_yuv": True, "vhl_g2d_crop": False,
    }, "migration overwrote operator-set capture keys"

    # (d) a second run changes nothing (migrate() feeds the result back in).
    once = migrate(strip_capture_keys(json.loads(BASE.read_text(encoding="utf-8"))))
    assert migrate(once) == once, "running the updater twice changed the document"


def check_g2d_copy_migration() -> None:
    # Bases up to 1.0.0.12 have no VHL_CAM.g2d_copy: the updater adds true and touches nothing else.
    base = json.loads(BASE.read_text(encoding="utf-8"))
    assert base["VHL_CAM"]["g2d_copy"] is True, "base does not carry g2d_copy true"
    old = operator_edits(json.loads(BASE.read_text(encoding="utf-8")))
    old["VHL_CAM"].pop("g2d_copy")
    migrated = migrate(old)
    assert migrated["VHL_CAM"]["g2d_copy"] is True, "updater did not add g2d_copy true"
    expected = migrate(operator_edits(json.loads(BASE.read_text(encoding="utf-8"))))
    assert migrated == expected, "g2d_copy migration changed another value"
    chosen = json.loads(BASE.read_text(encoding="utf-8"))
    chosen["VHL_CAM"]["g2d_copy"] = False
    assert migrate(chosen)["VHL_CAM"]["g2d_copy"] is False, "updater overwrote g2d_copy false"


def check_unfilled_keys_match_updater() -> None:
    # Top-level base keys the updater does not create must be exactly the ones start refuses to fill.
    base = json.loads(BASE.read_text(encoding="utf-8"))
    base["VHL_CAM"] = {}
    migrated = migrate(base)["VHL_CAM"]
    absent = set(json.loads(BASE.read_text(encoding="utf-8"))["VHL_CAM"]) - set(migrated)
    assert absent == set(camera_runtime_config._UNFILLED_VHL_KEYS), (
        f"updater leaves {sorted(absent)} unset but start refuses "
        f"{sorted(camera_runtime_config._UNFILLED_VHL_KEYS)}"
    )


CHANNELS = (("i2c2", "ch0"), ("i2c2", "ch1"), ("i2c1", "ch2"), ("i2c1", "ch3"))


def profiles(document: dict) -> list:
    return [document["VHL_CAM"][bus][channel]["profile"] for bus, channel in CHANNELS]


def codec_document(enc, channel_profiles) -> dict:
    # Base document with VHL_CAM.enc set (removed when None) and one profile per channel (removed when None).
    document = json.loads(BASE.read_text(encoding="utf-8"))
    if enc is None:
        document["VHL_CAM"].pop("enc")
    else:
        document["VHL_CAM"]["enc"] = enc
    for (bus, channel), profile in zip(CHANNELS, channel_profiles):
        if profile is None:
            document["VHL_CAM"][bus][channel].pop("profile")
        else:
            document["VHL_CAM"][bus][channel]["profile"] = list(profile)
    return document


def check_default_codec_migration() -> None:
    base = json.loads(BASE.read_text(encoding="utf-8"))
    assert base["VHL_CAM"]["enc"] == "h265", "base does not carry the default codec"
    assert profiles(base) == [[0, 0]] * 4, "base profiles are not the H.265 default"

    # (a) 1.0.0.8 format: no enc key, profiles at the old backfill default (H.264 Baseline) or absent.
    # The codec becomes h265, and the H.264 numbers, which are out of range for H.265, become the
    # H.265 default gstApp would fall back to at start. Nothing else may be touched.
    old = operator_edits(codec_document(None, [[9, 9], [9, 9], [9, 9], None]))
    migrated = migrate(old)
    assert migrated["VHL_CAM"]["enc"] == "h265", "document without enc did not get h265"
    assert profiles(migrated) == [[0, 0]] * 4, f"H.264 profile numbers survived under h265: {profiles(migrated)}"
    expected = migrate(operator_edits(json.loads(BASE.read_text(encoding="utf-8"))))
    assert migrated == expected, "codec migration changed a value other than enc and profile"
    assert migrate(migrated) == migrated, "running the updater twice changed the codec or profiles"

    # (b) explicit h265: in-range numbers survive, out-of-range numbers become 0 one element at a time,
    # and a missing key gets the H.265 default.
    hevc = migrate(codec_document("h265", [[2, 1], [10, 1], [9, 9], None]))
    assert hevc["VHL_CAM"]["enc"] == "h265"
    assert profiles(hevc) == [[2, 1], [0, 1], [0, 0], [0, 0]], f"h265 profiles: {profiles(hevc)}"

    # (c) an operator-chosen h264 survives with H.264 numbers; out-of-range numbers become 9.
    avc = migrate(codec_document("h264", [[10, 9], [0, 12], [9, 9], None]))
    assert avc["VHL_CAM"]["enc"] == "h264", "migration overwrote an explicit h264"
    assert profiles(avc) == [[10, 9], [9, 12], [9, 9], [9, 9]], f"h264 profiles: {profiles(avc)}"

    # (d) any other enc string is kept as written and handled like h264, which is what gstApp falls back to.
    other = migrate(codec_document("hevc", [[0, 0]] * 4))
    assert other["VHL_CAM"]["enc"] == "hevc", "migration rewrote an unknown enc string"
    assert profiles(other) == [[9, 9]] * 4, f"unknown enc profiles: {profiles(other)}"

    # (e) an enc that is not a string (a written null included) is treated like a missing key. Left as it
    # is, the runtime check would refuse the document at camera start now that enc is a base key.
    for bad in (None, False, 1, ["h264"]):
        document = codec_document("h264", [[9, 9]] * 4)
        document["VHL_CAM"]["enc"] = bad
        fixed = migrate(document)
        assert fixed["VHL_CAM"]["enc"] == "h265", f"non-string enc {bad!r} became {fixed['VHL_CAM']['enc']!r}"
        assert profiles(fixed) == [[0, 0]] * 4, f"non-string enc {bad!r} profiles: {profiles(fixed)}"

    # (f) values the updater must leave alone do not stop it from fixing the rest. Each updater step is
    # "jq ... > tmp && mv", so a jq error would skip the whole step silently and keep every channel's
    # H.264 numbers: a profile that is not an array stays as written while the other channels are fixed,
    # and a non-number element stays while its out-of-range neighbour is replaced.
    document = codec_document(None, [[9, 9], ["9", 9], [9, 9], [9, 9]])
    document["VHL_CAM"]["i2c2"]["ch0"]["profile"] = "9"
    odd = migrate(document)
    assert odd["VHL_CAM"]["enc"] == "h265"
    assert profiles(odd) == ["9", ["9", 0], [0, 0], [0, 0]], f"odd profiles: {profiles(odd)}"


def main() -> int:
    legacy = json.loads(BASE.read_text(encoding="utf-8"))
    for bus, channels in (("i2c2", ("ch0", "ch1")),
                          ("i2c1", ("ch2", "ch3"))):
        legacy["VHL_CAM"][bus].pop("crop_enable", None)
        legacy["VHL_CAM"][bus].pop("dz", None)
        for channel in channels:
            legacy["VHL_CAM"][bus][channel].pop("dz_x", None)
            legacy["VHL_CAM"][bus][channel].pop("dz_y", None)
            legacy["VHL_CAM"][bus][channel]["led_flash"].pop(
                "flash_delay", None
            )

    migrated = migrate(legacy)
    for bus, channels in (("i2c2", ("ch0", "ch1")),
                          ("i2c1", ("ch2", "ch3"))):
        for channel in channels:
            assert controls(migrated, bus, channel) == (False, 100, 32768, 32768), (
                f"legacy {bus}.{channel} did not receive safe crop defaults"
            )
            assert migrated["VHL_CAM"][bus][channel]["led_flash"][
                "flash_delay"
            ] == 128, f"legacy {bus}.{channel} did not receive LED delay default"

    customized = json.loads(BASE.read_text(encoding="utf-8"))
    expected = {
        ("i2c2", "ch0"): (True, 150, 12000, 22000),
        ("i2c2", "ch1"): (True, 150, 32000, 42000),
        ("i2c1", "ch2"): (True, 200, 14000, 24000),
        ("i2c1", "ch3"): (True, 200, 34000, 44000),
    }
    for (bus, channel), values in expected.items():
        crop_enable, dz, dz_x, dz_y = values
        customized["VHL_CAM"][bus]["crop_enable"] = crop_enable
        customized["VHL_CAM"][bus]["dz"] = dz
        customized["VHL_CAM"][bus][channel]["dz_x"] = dz_x
        customized["VHL_CAM"][bus][channel]["dz_y"] = dz_y

    preserved = migrate(customized)
    for key, values in expected.items():
        assert controls(preserved, *key) == values, (
            f"migration overwrote configured crop controls for {key[0]}.{key[1]}"
        )

    flash_customized = json.loads(BASE.read_text(encoding="utf-8"))
    flash_expected = {
        ("i2c2", "ch0"): 0,
        ("i2c2", "ch1"): 5,
        ("i2c1", "ch2"): 10,
        ("i2c1", "ch3"): 15,
    }
    for (bus, channel), delay in flash_expected.items():
        flash_customized["VHL_CAM"][bus][channel]["led_flash"][
            "flash_delay"
        ] = delay

    flash_preserved = migrate(flash_customized)
    for (bus, channel), delay in flash_expected.items():
        actual = flash_preserved["VHL_CAM"][bus][channel]["led_flash"][
            "flash_delay"
        ]
        assert actual == delay, (
            f"migration overwrote {bus}.{channel}.led_flash.flash_delay: "
            f"expected {delay}, got {actual}"
        )

    check_capture_key_migration()
    check_g2d_copy_migration()
    check_unfilled_keys_match_updater()
    check_default_codec_migration()

    print(
        "PASS: edgeconf migration backfills crop defaults and preserves "
        "MAX9296 crop/LED controls and the capture keys, and sets the default codec"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
