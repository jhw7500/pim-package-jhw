#!/usr/bin/env python3
"""Contract tests for the daemon-owned mutable camera runtime config."""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import stat
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock


ROOT = Path(__file__).resolve().parents[2]
MODULE_PATH = ROOT / "dist/pim/opt/pim/bin/camera_runtime_config.py"
EDGE_TEMPLATE_PATH = ROOT / "dist/pim/opt/pim/config/edgeconf_pim_base.json"
ORD_TEMPLATE_PATH = ROOT / "dist/pim/opt/pim/config/ord_vcm_conf.json"

spec = importlib.util.spec_from_file_location("camera_runtime_config", MODULE_PATH)
if spec is None or spec.loader is None:
    raise SystemExit("cannot load camera_runtime_config.py")
runtime = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = runtime
spec.loader.exec_module(runtime)


def edge(name: str, width: int = 1920) -> dict[str, object]:
    document = json.loads(EDGE_TEMPLATE_PATH.read_text(encoding="utf-8"))
    vhl = document["VHL_CAM"]
    vhl["vhl_name"] = name
    vhl["cam_width"] = width
    vhl["cam_height"] = 1080
    vhl["fps"] = 30
    return {"VHL_CAM": vhl, "NETWORK": document["NETWORK"]}


def ord_document() -> dict[str, object]:
    document = json.loads(ORD_TEMPLATE_PATH.read_text(encoding="utf-8"))
    document["ETC"]["camera_startup_grace_sec"] = 40
    document["SITE_NOTE"] = {"keep": True}
    document["VHL_CAM"] = {"vhl_name": "must-be-overridden"}
    return document


class RuntimeConfigTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temporary = tempfile.TemporaryDirectory(prefix="camera-runtime-config.")
        self.root = Path(self.temporary.name)
        self.source = self.root / "source"
        self.source.mkdir()
        self.ord = self.source / "ord_vcm_conf.json"
        self.write_json(self.ord, ord_document())

    def tearDown(self) -> None:
        self.temporary.cleanup()

    def write_json(self, path: Path, document: object) -> None:
        path.write_text(json.dumps(document), encoding="utf-8")

    def write_edge(self, name: str, *, mtime_ns: int, width: int = 1920) -> Path:
        path = self.source / name
        self.write_json(path, edge(name, width))
        os.utime(path, ns=(mtime_ns, mtime_ns))
        return path

    def candidate(self, name: str = "edgeconf_current.json") -> object:
        self.write_edge(name, mtime_ns=100)
        return runtime.merge_source_documents(self.source)

    def assert_cli_rejected(self, arguments: list[str]) -> None:
        with contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit):
                runtime.main(arguments)

    def assert_publish_rejected_without_change(self, document: object) -> None:
        active = self.candidate().document
        candidate_path = self.root / "candidate.json"
        runtime.write_json_atomic(candidate_path, active)
        runtime_dir = self.root / "runtime"
        published = runtime.atomic_publish(candidate_path, runtime_dir)
        active_bytes = published.read_bytes()
        self.write_json(candidate_path, document)
        with self.assertRaises(runtime.ConfigError):
            runtime.atomic_publish(candidate_path, runtime_dir)
        self.assertEqual(active_bytes, published.read_bytes())

    def test_selects_newest_regular_file_by_nanosecond_mtime(self) -> None:
        older = self.write_edge("edgeconf_old.json", mtime_ns=100)
        newer = self.write_edge("edgeconf_new.json", mtime_ns=101)
        selected = runtime.select_latest_edgeconf(self.source)
        self.assertEqual(newer, selected.path)
        self.assertNotEqual(older, selected.path)
        self.assertEqual(101, selected.mtime_ns)

    def test_same_mtime_uses_lexical_tie_break(self) -> None:
        self.write_edge("edgeconf_b.json", mtime_ns=100)
        expected = self.write_edge("edgeconf_a.json", mtime_ns=100)
        self.assertEqual(expected, runtime.select_latest_edgeconf(self.source).path)

    def test_directories_and_symlinks_are_not_source_candidates(self) -> None:
        self.write_edge("edgeconf_real.json", mtime_ns=100)
        (self.source / "edgeconf_directory.json").mkdir()
        target = self.root / "target.json"
        self.write_json(target, edge("symlink"))
        (self.source / "edgeconf_link.json").symlink_to(target)
        self.assertEqual(
            self.source / "edgeconf_real.json",
            runtime.select_latest_edgeconf(self.source).path,
        )

    def test_malformed_newest_json_does_not_fall_back_to_older_file(self) -> None:
        self.write_edge("edgeconf_old.json", mtime_ns=100)
        newest = self.source / "edgeconf_new.json"
        newest.write_text("{broken", encoding="utf-8")
        os.utime(newest, ns=(101, 101))
        with self.assertRaises(runtime.ConfigError):
            runtime.merge_source_documents(self.source)

    def test_missing_or_non_object_required_sections_fail_validation(self) -> None:
        document = ord_document()
        edge_document = edge("valid")
        document["VHL_CAM"] = edge_document["VHL_CAM"]
        document["NETWORK"] = edge_document["NETWORK"]
        for key in ("VHL_CAM", "NETWORK", "ORD", "VCM"):
            missing = dict(document)
            missing.pop(key)
            with self.subTest(key=key, form="missing"):
                with self.assertRaises(runtime.ConfigError):
                    runtime.validate_runtime(missing)
            invalid = dict(document)
            invalid[key] = []
            with self.subTest(key=key, form="non-object"):
                with self.assertRaises(runtime.ConfigError):
                    runtime.validate_runtime(invalid)

    def test_merge_keeps_complete_ord_document_and_edge_vhl_wins(self) -> None:
        self.write_edge("edgeconf_current.json", mtime_ns=100)
        candidate = runtime.merge_source_documents(self.source)
        self.assertEqual("edgeconf_current.json", candidate.document["VHL_CAM"]["vhl_name"])
        self.assertEqual(
            "199.10.100.20",
            candidate.document["NETWORK"]["ETH1"]["client_ip_addr"],
        )
        self.assertEqual(
            {
                "ping_check_enable",
                "client_ip_addr",
                "ping_max_fail_count",
            },
            set(candidate.document["NETWORK"]["ETH1"]),
        )
        self.assertEqual({"keep": True}, candidate.document["SITE_NOTE"])
        self.assertEqual(10007, candidate.document["ORD"]["port_num"])
        self.assertFalse(candidate.document["ORD"]["vib_enable"])
        self.assertEqual(self.ord, candidate.ord_path)

    def test_native_boolean_fields_reject_integers_without_replacing_runtime(self) -> None:
        document = self.candidate().document
        document["VHL_CAM"]["i2c2"]["ch0"]["enable"] = 1
        self.assert_publish_rejected_without_change(document)

    def test_native_arrays_reject_oversize_and_wrong_element_types(self) -> None:
        oversized = self.candidate().document
        oversized["VHL_CAM"]["i2c2"]["ch0"]["bps"] = [2048, 2048, 2048]
        self.assert_publish_rejected_without_change(oversized)

        wrong_element = self.candidate().document
        wrong_element["VHL_CAM"]["i2c2"]["ch0"]["bps"] = [2048, True]
        self.assert_publish_rejected_without_change(wrong_element)

    def test_missing_native_nested_objects_and_fields_do_not_replace_runtime(self) -> None:
        missing_i2c = self.candidate().document
        del missing_i2c["VHL_CAM"]["i2c2"]
        self.assert_publish_rejected_without_change(missing_i2c)

        missing_channel = self.candidate().document
        del missing_channel["VHL_CAM"]["i2c1"]["ch3"]
        self.assert_publish_rejected_without_change(missing_channel)

        missing_field = self.candidate().document
        del missing_field["VHL_CAM"]["i2c2"]["ch0"]["hflip"]
        self.assert_publish_rejected_without_change(missing_field)

    def test_non_finite_numbers_do_not_replace_runtime(self) -> None:
        for label, value in (("nan", float("nan")), ("infinity", float("inf")), ("negative infinity", -float("inf"))):
            with self.subTest(label=label):
                document = self.candidate().document
                document["SITE_NOTE"]["number"] = value
                self.assert_publish_rejected_without_change(document)

    def test_invalid_ranges_and_paths_do_not_replace_runtime(self) -> None:
        zero_width = self.candidate().document
        zero_width["VHL_CAM"]["cam_width"] = 0
        self.assert_publish_rejected_without_change(zero_width)

        invalid_port = self.candidate().document
        invalid_port["ORD"]["port_num"] = 65536
        self.assert_publish_rejected_without_change(invalid_port)

        relative_path = self.candidate().document
        relative_path["VHL_CAM"]["tmp_path"] = "relative/path"
        self.assert_publish_rejected_without_change(relative_path)

    def test_capture_keys_are_required_typed_and_subsampling_is_any_integer(self) -> None:
        capture_keys = (
            ("capture", "subsampling"),
            ("capture", "g2d_crop"),
            ("capture", "direct_yuv"),
            (None, "g2d_crop"),
            (None, "g2d_copy"),
        )

        def with_value(parent, key, value):
            document = self.candidate().document
            holder = document["VHL_CAM"] if parent is None else document["VHL_CAM"][parent]
            if value is KeyError:
                del holder[key]
            else:
                holder[key] = value
            return document

        # The base-derived document validates with the defaults.
        base = self.candidate().document
        runtime.validate_runtime(base)
        self.assertEqual(444, base["VHL_CAM"]["capture"]["subsampling"])
        self.assertIs(True, base["VHL_CAM"]["capture"]["g2d_crop"])
        self.assertIs(False, base["VHL_CAM"]["capture"]["direct_yuv"])
        self.assertIs(True, base["VHL_CAM"]["g2d_crop"])
        self.assertIs(True, base["VHL_CAM"]["g2d_copy"])

        for parent, key in capture_keys:
            with self.subTest(missing=key, parent=parent):
                with self.assertRaises(runtime.ConfigError):
                    runtime.validate_runtime(with_value(parent, key, KeyError))
        for parent, key in capture_keys[1:]:
            with self.subTest(integer_for_boolean=key, parent=parent):
                with self.assertRaises(runtime.ConfigError):
                    runtime.validate_runtime(with_value(parent, key, 1))
        for label, value in (("string", "420"), ("boolean", True)):
            with self.subTest(subsampling=label):
                with self.assertRaises(runtime.ConfigError):
                    runtime.validate_runtime(with_value("capture", "subsampling", value))
        # 411 is not a chroma mode gstApp knows; the check passes it on and
        # gstApp logs a warning and uses 444.
        for value in (444, 422, 420, 411):
            with self.subTest(subsampling=value):
                runtime.validate_runtime(with_value("capture", "subsampling", value))

    def write_edge_without(self, removals, *, name="edgeconf_old.json", edit=None) -> Path:
        document = edge(name)
        vhl = document["VHL_CAM"]
        for path in removals:
            holder = vhl
            for part in path[:-1]:
                holder = holder[part]
            del holder[path[-1]]
        if edit is not None:
            edit(vhl)
        path = self.source / name
        self.write_json(path, document)
        os.utime(path, ns=(100, 100))
        return path

    def stage_main(self):
        candidate_path = self.root / "candidate.json"
        result_path = self.root / "stage-result.json"
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = runtime.main(["stage", "--source-root", str(self.source), "--candidate", str(candidate_path), "--result", str(result_path)])
        self.assertEqual(0, code)
        return json.loads(candidate_path.read_text(encoding="utf-8")), stdout.getvalue()

    def test_stage_fills_missing_capture_keys_from_base_without_touching_source(self) -> None:
        source = self.write_edge_without(
            [("capture", "subsampling"), ("capture", "g2d_crop"), ("capture", "direct_yuv"), ("g2d_crop",)]
        )
        before = source.read_bytes()
        document, output = self.stage_main()
        vhl = document["VHL_CAM"]
        self.assertEqual(
            [444, True, True, False],
            [vhl["capture"]["subsampling"], vhl["capture"]["g2d_crop"], vhl["g2d_crop"], vhl["capture"]["direct_yuv"]],
        )
        self.assertEqual(before, source.read_bytes())
        runtime.validate_runtime(document)
        line, = output.splitlines()
        self.assertTrue(line.startswith("FILLED 4 "), line)
        self.assertEqual(
            {"VHL_CAM.capture.subsampling", "VHL_CAM.capture.g2d_crop", "VHL_CAM.capture.direct_yuv", "VHL_CAM.g2d_crop"},
            set(line.split(" ", 2)[2].split(",")),
        )

    def stage_rejected(self):
        """Run stage expecting a refusal; return (exit code, stderr)."""
        candidate_path = self.root / "candidate-refused.json"
        with contextlib.redirect_stderr(io.StringIO()) as stderr:
            with self.assertRaises(SystemExit) as raised:
                runtime.main(["stage", "--source-root", str(self.source), "--candidate", str(candidate_path), "--result", str(self.root / "result-refused.json")])
        self.assertFalse(candidate_path.exists())
        return raised.exception.code, stderr.getvalue()

    def test_stage_fills_single_keys_inside_existing_objects(self) -> None:
        removals = [("i2c2", "crop_enable"), ("i2c2", "dz"), ("capture", "subsampling"), ("g2d_crop",)]
        for key in ("dz_x", "dz_y", "gop", "profile", "quant", "qp_min", "qp_max"):
            removals.append(("i2c2", "ch0", key))
        self.write_edge_without(removals)
        document, output = self.stage_main()
        runtime.validate_runtime(document)
        base = json.loads(EDGE_TEMPLATE_PATH.read_text(encoding="utf-8"))["VHL_CAM"]
        self.assertEqual(base["i2c2"]["dz"], document["VHL_CAM"]["i2c2"]["dz"])
        self.assertEqual(base["i2c2"]["ch0"]["qp_max"], document["VHL_CAM"]["i2c2"]["ch0"]["qp_max"])
        paths = output.strip().split(" ", 2)[2].split(",")
        expected = {"VHL_CAM." + ".".join(path) for path in removals}
        self.assertEqual(expected, set(paths))
        self.assertEqual(f"FILLED {len(paths)} ", output[: len(f"FILLED {len(paths)} ")])

    def test_stage_refuses_missing_objects_and_names_the_root(self) -> None:
        for root in (("queue_tune",), ("i2c1", "ch3"), ("capture",), ("i2c2",)):
            with self.subTest(missing=root):
                self.write_edge_without([root])
                code, reason = self.stage_rejected()
                self.assertEqual(2, code)
                dotted = "VHL_CAM." + ".".join(root)
                self.assertIn(f"({dotted})", reason)
                self.assertIn("update_edgeconf", reason)

    def test_stage_refuses_old_format_with_channels_under_vhl_cam(self) -> None:

        def edit(vhl):
            vhl["ch0"] = vhl["i2c2"].pop("ch0")
            vhl["ch1"] = vhl["i2c2"].pop("ch1")
            vhl["ch2"] = vhl["i2c1"].pop("ch2")
            vhl["ch3"] = vhl["i2c1"].pop("ch3")
            del vhl["i2c1"], vhl["i2c2"]
            vhl["ch1"]["enable"] = False

        self.write_edge_without([], edit=edit)
        code, reason = self.stage_rejected()
        self.assertEqual(2, code)
        self.assertIn("VHL_CAM.i2c2", reason)
        self.assertIn("update_edgeconf", reason)
        self.assertIn("VHL_CAM.i2c2,VHL_CAM.i2c1", reason)

    def test_unfilled_site_keys_exist_in_base_and_are_refused_when_missing(self) -> None:
        base = json.loads(EDGE_TEMPLATE_PATH.read_text(encoding="utf-8"))["VHL_CAM"]
        self.assertEqual(8, len(runtime._UNFILLED_VHL_KEYS))
        for key in runtime._UNFILLED_VHL_KEYS:
            self.assertIn(key, base)
            with self.subTest(missing=key):
                path = self.write_edge_without([(key,)])
                code, reason = self.stage_rejected()
                self.assertEqual(2, code)
                self.assertIn(f"(VHL_CAM.{key})", reason)
                self.assertIn(str(path), reason)

    def test_refusal_message_lists_six_paths_then_counts_the_rest(self) -> None:
        keys = runtime._UNFILLED_VHL_KEYS
        self.write_edge_without([(key,) for key in keys] + [("queue_tune",)])
        code, reason = self.stage_rejected()
        self.assertEqual(2, code)
        template_order = [key for key in runtime._consumed_schema()["VHL_CAM"] if key in keys or key == "queue_tune"]
        listed = ",".join("VHL_CAM." + key for key in template_order[:6])
        self.assertIn(f"({listed},+3 more); run update_edgeconf to migrate an older file, and set site keys by hand: ", reason)

    def test_merge_twice_does_not_pollute_the_packaged_template(self) -> None:
        base = json.loads(EDGE_TEMPLATE_PATH.read_text(encoding="utf-8"))["VHL_CAM"]
        self.write_edge_without([("capture", "subsampling"), ("i2c2", "dz")])
        first = runtime.merge_source_documents(self.source)
        first.document["VHL_CAM"]["capture"]["subsampling"] = 1
        first.document["VHL_CAM"]["i2c2"]["dz"] = -1
        second = runtime.merge_source_documents(self.source)
        self.assertEqual(base["capture"]["subsampling"], second.document["VHL_CAM"]["capture"]["subsampling"])
        self.assertEqual(base["i2c2"]["dz"], second.document["VHL_CAM"]["i2c2"]["dz"])
        self.assertEqual(base, runtime._consumed_schema()["VHL_CAM"])

    def test_stage_fills_a_missing_codec_with_the_base_default(self) -> None:
        self.assertEqual("h265", json.loads(EDGE_TEMPLATE_PATH.read_text(encoding="utf-8"))["VHL_CAM"]["enc"])
        source = self.write_edge_without([("enc",)])
        before = source.read_bytes()
        document, output = self.stage_main()
        self.assertEqual("h265", document["VHL_CAM"]["enc"])
        self.assertEqual(before, source.read_bytes())
        runtime.validate_runtime(document)
        self.assertEqual("FILLED 1 VHL_CAM.enc", output.strip())

    def test_stage_keeps_an_explicit_codec(self) -> None:
        def edit(vhl):
            vhl["enc"] = "h264"

        self.write_edge_without([], edit=edit)
        document, output = self.stage_main()
        self.assertEqual("h264", document["VHL_CAM"]["enc"])
        self.assertNotIn("FILLED", output)

    def test_stage_rejects_a_codec_that_is_not_a_string(self) -> None:
        # enc is a base key, so a present value of another type (a written null included) is refused
        # like any other wrong-typed base key; only an absent key is filled.
        for bad in (None, False, 1):
            with self.subTest(enc=bad):
                self.write_edge_without([], edit=lambda vhl, bad=bad: vhl.update(enc=bad))
                with self.assertRaises(SystemExit):
                    with contextlib.redirect_stderr(io.StringIO()) as stderr:
                        runtime.main(["stage", "--source-root", str(self.source), "--candidate", str(self.root / "c.json"), "--result", str(self.root / "r.json")])
                self.assertIn("runtime.VHL_CAM.enc must be str", stderr.getvalue())
                self.assertFalse((self.root / "c.json").exists())

    def test_stage_keeps_operator_values_and_prints_nothing_when_nothing_is_filled(self) -> None:
        def edit(vhl):
            vhl["capture"]["subsampling"] = 420
            vhl["capture"]["g2d_crop"] = False
            vhl["capture"]["direct_yuv"] = True
            vhl["g2d_crop"] = False

        self.write_edge_without([], edit=edit)
        document, output = self.stage_main()
        vhl = document["VHL_CAM"]
        self.assertEqual(
            [420, False, True, False],
            [vhl["capture"]["subsampling"], vhl["capture"]["g2d_crop"], vhl["capture"]["direct_yuv"], vhl["g2d_crop"]],
        )
        self.assertEqual("", output)

        # a partially filled document keeps explicit values next to filled ones
        self.write_edge_without([("capture", "direct_yuv"), ("g2d_crop",)], edit=lambda v: v["capture"].update(subsampling=420, g2d_crop=False))
        document, output = self.stage_main()
        vhl = document["VHL_CAM"]
        self.assertEqual(420, vhl["capture"]["subsampling"])
        self.assertIs(False, vhl["capture"]["g2d_crop"])
        self.assertIs(False, vhl["capture"]["direct_yuv"])
        self.assertIs(True, vhl["g2d_crop"])
        self.assertTrue(output.startswith("FILLED 2 "), output)

    def test_stage_still_rejects_wrong_typed_source_values(self) -> None:
        self.write_edge_without([("g2d_crop",)], edit=lambda v: v.update(capture=True))
        with self.assertRaises(SystemExit):
            with contextlib.redirect_stderr(io.StringIO()) as stderr:
                runtime.main(["stage", "--source-root", str(self.source), "--candidate", str(self.root / "c.json"), "--result", str(self.root / "r.json")])
        self.assertIn("runtime.VHL_CAM.capture must be an object", stderr.getvalue())
        self.assertFalse((self.root / "c.json").exists())

    def test_published_runtime_without_new_keys_is_still_rejected(self) -> None:
        document = self.candidate().document
        del document["VHL_CAM"]["capture"]["direct_yuv"]
        with self.assertRaises(runtime.ConfigError):
            runtime.validate_runtime(document)

    def test_stage_result_contains_only_source_path_and_mtime(self) -> None:
        selected = self.write_edge("edgeconf_current.json", mtime_ns=100)
        candidate_path = self.root / "candidate.json"
        result_path = self.root / "stage-result.json"
        self.assertEqual(0, runtime.main(["stage", "--source-root", str(self.source), "--candidate", str(candidate_path), "--result", str(result_path)]))
        self.assertEqual(
            {"path": str(selected), "mtime_ns": 100},
            json.loads(result_path.read_text(encoding="utf-8")),
        )

    def test_stage_result_does_not_require_mapping_union(self) -> None:
        class Python38Dict(dict):
            def __or__(self, other: object) -> object:
                raise TypeError("unsupported operand type(s) for |: 'dict' and 'dict'")

        selected = self.write_edge("edgeconf_current.json", mtime_ns=100)
        candidate_path = self.root / "candidate.json"
        result_path = self.root / "stage-result.json"
        arguments = [
            "stage", "--source-root", str(self.source),
            "--candidate", str(candidate_path), "--result", str(result_path),
        ]
        with mock.patch.object(
            runtime, "asdict", return_value=Python38Dict(mtime_ns=100)
        ):
            try:
                status = runtime.main(arguments)
            except TypeError as error:
                self.fail(f"stage required Python 3.9 mapping union: {error}")
        self.assertEqual(0, status)
        self.assertEqual(
            {"path": str(selected), "mtime_ns": 100},
            json.loads(result_path.read_text(encoding="utf-8")),
        )

    def test_stage_rejects_source_output_aliases_without_mutating_sources(self) -> None:
        selected = self.write_edge("edgeconf_current.json", mtime_ns=100)
        source_bytes = (selected.read_bytes(), self.ord.read_bytes())
        candidate_alias = self.root / "candidate-alias.json"
        candidate_alias.symlink_to(selected)
        for label, candidate_path, result_path in (
            ("candidate source", selected, self.root / "stage-result.json"),
            ("result source", self.root / "candidate.json", self.ord),
            ("candidate symlink", candidate_alias, self.root / "stage-result.json"),
        ):
            with self.subTest(label=label):
                self.assert_cli_rejected(
                    [
                        "stage",
                        "--source-root",
                        str(self.source),
                        "--candidate",
                        str(candidate_path),
                        "--result",
                        str(result_path),
                    ]
                )
                self.assertEqual(source_bytes, (selected.read_bytes(), self.ord.read_bytes()))

    def test_plan_rejects_input_output_aliases_without_mutating_inputs(self) -> None:
        document = self.candidate().document
        for label, output_kind in (("current input", "current"), ("candidate symlink", "symlink")):
            with self.subTest(label=label):
                current_path = self.root / f"current-{output_kind}.json"
                candidate_path = self.root / f"candidate-{output_kind}.json"
                runtime.write_json_atomic(current_path, document)
                runtime.write_json_atomic(candidate_path, document)
                output_path = current_path
                if output_kind == "symlink":
                    output_path = self.root / "plan-output-alias.json"
                    output_path.symlink_to(candidate_path)
                before = (current_path.read_bytes(), candidate_path.read_bytes())
                self.assert_cli_rejected(
                    [
                        "plan",
                        "--current",
                        str(current_path),
                        "--candidate",
                        str(candidate_path),
                        "--output",
                        str(output_path),
                    ]
                )
                self.assertEqual(before, (current_path.read_bytes(), candidate_path.read_bytes()))

    def test_publish_is_atomic_mode_0640_and_repairs_relative_aliases(self) -> None:
        candidate = self.candidate()
        candidate_path = self.root / "candidate.json"
        runtime.write_json_atomic(candidate_path, candidate.document)
        runtime_dir = self.root / "runtime"
        published = runtime.atomic_publish(candidate_path, runtime_dir)
        self.assertEqual(runtime_dir / runtime.RUNTIME_NAME, published)
        self.assertEqual(0o640, stat.S_IMODE(published.stat().st_mode))
        self.assertFalse(list(runtime_dir.glob(".pim_runtime.json.*")))
        for alias in runtime.ALIAS_NAMES:
            alias_path = runtime_dir / alias
            self.assertTrue(alias_path.is_symlink())
            self.assertEqual(runtime.RUNTIME_NAME, os.readlink(alias_path))

    def test_publish_rejects_symlink_runtime_directory_and_final_path(self) -> None:
        candidate = self.candidate()
        candidate_path = self.root / "candidate.json"
        runtime.write_json_atomic(candidate_path, candidate.document)
        target = self.root / "target"
        target.mkdir()
        symlink_dir = self.root / "runtime-link"
        symlink_dir.symlink_to(target, target_is_directory=True)
        with self.assertRaises(runtime.ConfigError):
            runtime.atomic_publish(candidate_path, symlink_dir)
        runtime_dir = self.root / "runtime"
        runtime_dir.mkdir()
        (runtime_dir / runtime.RUNTIME_NAME).symlink_to(candidate_path)
        with self.assertRaises(runtime.ConfigError):
            runtime.atomic_publish(candidate_path, runtime_dir)

    def test_later_stage_restores_values_after_manual_runtime_edit(self) -> None:
        first = self.candidate("edgeconf_initial.json")
        candidate_path = self.root / "candidate.json"
        runtime.write_json_atomic(candidate_path, first.document)
        runtime_dir = self.root / "runtime"
        published = runtime.atomic_publish(candidate_path, runtime_dir)
        edited = json.loads(published.read_text(encoding="utf-8"))
        edited["VHL_CAM"]["vhl_name"] = "manual"
        published.write_text(json.dumps(edited), encoding="utf-8")
        self.write_edge("edgeconf_later.json", mtime_ns=101, width=3840)
        later = runtime.merge_source_documents(self.source)
        runtime.write_json_atomic(candidate_path, later.document)
        runtime.atomic_publish(candidate_path, runtime_dir)
        self.assertEqual("edgeconf_later.json", json.loads(published.read_text(encoding="utf-8"))["VHL_CAM"]["vhl_name"])

    def test_stage_publish_and_plan_do_not_modify_selected_sources(self) -> None:
        selected = self.write_edge("edgeconf_current.json", mtime_ns=100)
        before = (selected.read_bytes(), self.ord.read_bytes())
        candidate = runtime.merge_source_documents(self.source)
        candidate_path = self.root / "candidate.json"
        runtime.write_json_atomic(candidate_path, candidate.document)
        runtime.atomic_publish(candidate_path, self.root / "runtime")
        runtime.classify_change(candidate.document, candidate.document)
        self.assertEqual(before, (selected.read_bytes(), self.ord.read_bytes()))

    def test_semantic_equality_ignores_json_key_order_and_whitespace(self) -> None:
        current = self.candidate().document
        reordered = json.loads(json.dumps(current, indent=4, sort_keys=True))
        plan = runtime.classify_change(current, reordered)
        self.assertFalse(plan.semantic_change)
        self.assertFalse(plan.hardware_change)
        self.assertEqual([], list(plan.steps))

    def test_hardware_projection_contains_only_centralized_hardware_fields(self) -> None:
        document = self.candidate().document
        document["VHL_CAM"]["unrelated"] = "not hardware"
        document["VHL_CAM"]["v4l_map"] = {"capture": "/dev/video0"}
        projection = runtime.hardware_projection(document)
        self.assertNotIn("unrelated", json.dumps(projection))
        self.assertEqual(1920, projection["cam_width"])
        self.assertEqual({"capture": "/dev/video0"}, projection["v4l_map"])

    def test_change_plan_unions_each_section_once_and_hard_reset_precedes_restarts(self) -> None:
        current = self.candidate().document
        changed = json.loads(json.dumps(current))
        changed["VHL_CAM"]["cam_width"] = 3840
        changed["NETWORK"]["ETH1"]["client_ip_addr"] = "199.10.100.30"
        changed["ORD"]["port_num"] = 10008
        changed["VCM"]["port_num"] = 10010
        changed["ETC"]["camera_startup_grace_sec"] = 41
        changed["SITE_NOTE"] = {"keep": False}
        plan = runtime.classify_change(current, changed)
        self.assertTrue(plan.semantic_change)
        self.assertTrue(plan.hardware_change)
        self.assertEqual(
            ["VHL_CAM", "NETWORK", "ORD", "VCM", "ETC", "SCRIPT"],
            list(plan.changed_sections),
        )
        self.assertEqual(["camera_hard_reset", "policy_reload"], list(plan.steps))

    def test_non_hardware_vhl_restart_and_section_specific_steps(self) -> None:
        current = self.candidate().document
        changed = json.loads(json.dumps(current))
        changed["VHL_CAM"]["vhl_name"] = "new-name"
        changed["ORD"]["port_num"] = 10008
        changed["VCM"]["port_num"] = 10010
        changed["ETC"]["camera_startup_grace_sec"] = 41
        plan = runtime.classify_change(current, changed)
        self.assertFalse(plan.hardware_change)
        self.assertEqual(
            ["gstapp_restart", "ord_restart", "vcm_restart", "policy_reload"],
            list(plan.steps),
        )

    def test_known_section_changes_are_not_script_only_changes(self) -> None:
        current = self.candidate().document
        changed = json.loads(json.dumps(current))
        changed["ORD"]["port_num"] = 10008
        plan = runtime.classify_change(current, changed)
        self.assertEqual(["ORD"], list(plan.changed_sections))
        self.assertEqual(["ord_restart"], list(plan.steps))

    def test_network_change_restarts_the_bg_snapshot_owner(self) -> None:
        current = self.candidate().document
        changed = json.loads(json.dumps(current))
        changed["NETWORK"]["ETH1"]["client_ip_addr"] = "199.10.100.30"
        plan = runtime.classify_change(current, changed)
        self.assertFalse(plan.hardware_change)
        self.assertEqual(["NETWORK"], list(plan.changed_sections))
        self.assertEqual(["gstapp_restart"], list(plan.steps))


if __name__ == "__main__":
    unittest.main(verbosity=2)
