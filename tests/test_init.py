"""Profile provenance and packaging checks, separate from HDL simulation."""
import hashlib
import json
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
PROFILE = ROOT / "rtl/capture/camera_ov5640_profile.v"


def literal_cases(field, rotated):
    # Deliberately limited to this ROM's explicit literal case entries.
    text = PROFILE.read_text()
    pairs = re.findall(r"\b(\d+|LAST_CHECK_INDEX):\s*" + field + r"\s*=([^;]+);", text)
    result = {}
    for number, expression in pairs:
        index = 38 if number == "LAST_CHECK_INDEX" else int(number)
        if index in result:
            raise AssertionError(f"Duplicate {field} index {index}")
        literals = re.findall(r"24'h([0-9a-f]{6})", expression)
        if re.fullmatch(r"\s*24'h[0-9a-f]{6}\s*", expression):
            result[index] = int(literals[0], 16)
        elif re.fullmatch(
                r"\s*ROTATE_180 \? 24'h[0-9a-f]{6} : 24'h[0-9a-f]{6}\s*",
                expression):
            result[index] = int(literals[0 if rotated else 1], 16)
        else:
            raise AssertionError(f"Unsupported ROM expression: {expression}")
    return result


def digest(entries, count):
    return hashlib.sha256(
        b"".join(entries[i].to_bytes(3, "big") for i in range(count))
    ).hexdigest()


class InitTests(unittest.TestCase):
    def test_profile_matches_pinned_reference(self):
        # Canonical word digests recorded from the read-only reference,
        # HALF_RATE=0. No test/build reads the reference directory.
        expected = (
            ("ba8bccbc143b49d54b192988dfdbc6a6c6b2576c753f07608e97cf9d79aff269",
             "daf6bd8d22d15ef6800434c1ebfde04076b53f5ecfe1d7b7b1aefdd14a3f7ea4"),
            ("8bb2693b5146a293dfe3afaa96f5a6cad39f4c447ed85f0392b202fe36a31161",
             "16dd8058c2c3064a580ecb4acc017655209f40c35b68d9d664d811fda25b1504"),
        )
        for rotated, (table_hash, checks_hash) in enumerate(expected):
            entries = literal_cases("entry", rotated)
            checks = literal_cases("check_entry", rotated)
            self.assertEqual(set(entries), set(range(259)))
            self.assertEqual(set(checks), set(range(39)))
            self.assertEqual(digest(entries, 259), table_hash)
            self.assertEqual(digest({**checks, 34: checks[38]}, 35), checks_hash)
            self.assertEqual(tuple(checks[i] for i in range(34, 39)),
                             (0x474020, 0x300E58, 0x3017FF, 0x3018FF, 0x300802))
            self.assertEqual(entries[209], 0x303521)
            self.assertEqual(entries[2], 0xFFFF64)
            self.assertEqual(entries[258], 0xFFFF64)

    def test_readback_matches_final_writes(self):
        pad_masks = {35: 0x1C, 36: 0x7F, 37: 0xF0}
        for rotated in (False, True):
            memory = {}
            for _, word in sorted(literal_cases("entry", rotated).items()):
                if word >> 8 != 0xFFFF:
                    memory[word >> 8] = word & 0xFF
            for index, word in literal_cases("check_entry", rotated).items():
                if index == 34:
                    self.assertNotIn(word >> 8, memory)
                    continue
                mask = 0xC0 if index == 38 else pad_masks.get(index, 0xFF)
                self.assertEqual(memory[word >> 8] & mask, (word & 0xFF) & mask)
        text = PROFILE.read_text()
        for index, mask in {34: 0x2C, **pad_masks}.items():
            self.assertIn(f"(check_index == {index}) ? 8'h{mask:02x}", text)
        self.assertIn("GAIN_CHECK = OFFICE_WB ? 6'd45 : 6'd38", text)
        self.assertIn("COLOR_BAR_CHECK = GAIN_CHECK + (LIMIT_GAIN ? 6'd2 : 6'd0)", text)
        self.assertIn("LAST_CHECK_INDEX = COLOR_BAR_CHECK + (SENSOR_COLOR_BAR ? 6'd1 : 6'd0)", text)
        self.assertIn("(check_index == LAST_CHECK_INDEX) ? 8'hc0 : 8'hff", text)

    def test_image_quality_is_opt_in(self):
        for module in ("camera_frontend", "camera_ov5640_init", "camera_ov5640_profile"):
            text = (PROFILE.parent / (module + ".v")).read_text()
            for name in ("OFFICE_WB", "LIMIT_GAIN"):
                self.assertIn(f"parameter {name} = 0", text)
                if module != "camera_ov5640_profile":
                    self.assertIn(f".{name}({name})", text)
        self.assertIn("if (entry_last)", (PROFILE.parent / "camera_ov5640_init.v").read_text())

    def test_sensor_color_bar_is_opt_in(self):
        profile = PROFILE.read_text()
        initializer = (PROFILE.parent / "camera_ov5640_init.v").read_text()
        for text in (profile, initializer):
            self.assertIn("parameter SENSOR_COLOR_BAR = 0", text)
        self.assertIn(".SENSOR_COLOR_BAR(SENSOR_COLOR_BAR)", initializer)
        self.assertIn("COLOR_BAR_WORD = 24'h503d80", profile)
        self.assertIn("if (SENSOR_COLOR_BAR && index == BASE_LAST_INDEX) entry = COLOR_BAR_WORD", profile)
        self.assertIn("else if (SENSOR_COLOR_BAR && entry_last) entry = 24'hffff64", profile)
        self.assertIn("if (SENSOR_COLOR_BAR && check_index == COLOR_BAR_CHECK) check_entry = COLOR_BAR_WORD", profile)
        self.assertIn("LAST_CHECK_INDEX: check_entry=24'h300802", profile)

    def test_isolated_project(self):
        config = json.loads((ROOT / "project/init.json").read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(config["part"], baseline["part"])
        self.assertEqual(config["top"], "camera_ov5640_init")
        self.assertEqual(config["constraints"], [])
        self.assertEqual(len(config["sources"]), 3)
        for relative in config["sources"]:
            path = (ROOT / relative).resolve()
            self.assertTrue(path.is_relative_to(ROOT))
            self.assertTrue(path.is_file())
            self.assertNotIn(relative, baseline["sources"])
        self.assertNotIn("camera_ov5640_init",
                         (ROOT / "rtl/board/dual_camera_top.v").read_text())

    def test_single_transport_and_no_clock_generation(self):
        module = (ROOT / "rtl/capture/camera_ov5640_init.v").read_text()
        self.assertEqual(module.count("camera_sccb_master #("), 1)
        for value in ("startup_ready", "start && start_ready",
                      "16'h5640", "ERR_STARTUP_LOST", "compare_mask",
                      "MS_CYCLES * entry[7:0]"):
            self.assertIn(value, module)
        for value in ("HALF_RATE", "posedge scl", "posedge sda", "GTP_", "PLL"):
            self.assertNotIn(value, module)

    def test_simulation_entry(self):
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertRegex(setup, r"\[ValidateSet\([^\r\n)]*'Init'[^\r\n)]*\)\]\[string\]\$Suite\b")
        self.assertIn("project/init.json", build)
        self.assertIn("camera_init_tb", setup)
        self.assertIn("0..25", setup)
        self.assertIn("PASS camera_init_case_$_", setup)
        self.assertIn("PASS camera_color_bar fault=0 writes=258 reads=44", setup)
        self.assertIn("PASS camera_color_bar fault=24 writes=258 reads=43", setup)
        self.assertIn("PASS camera_init_tb", setup)
        self.assertIn("testbench/ov5640_sccb_model.v", setup)
        bench = (ROOT / "sim/camera_init_tb.v").read_text()
        model = (ROOT / "sim/ov5640_sccb_model.v").read_text()
        self.assertIn(".ROTATE_180(1)", bench)
        self.assertIn(".CLOCK_HZ(1250000)", bench)
        self.assertIn("model_reads != 43", bench)
        self.assertIn("model_writes != 257", bench)
        self.assertIn("registers[address]", model)
        self.assertIn("parameter integer TABLE_WAIT_NS = 100000000", model)
        self.assertIn("$time - reset_written_at < TABLE_WAIT_NS", model)
        self.assertIn("$time - configuration_written_at < TABLE_WAIT_NS", model)
        self.assertNotIn("force ", model)


if __name__ == "__main__":
    unittest.main(verbosity=2)
