"""Offline audit consistency only; not pin, electrical or timing signoff."""
import json
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]


class BoardAuditTests(unittest.TestCase):
    def setUp(self):
        self.audit = json.loads(
            (ROOT / "docs/board_camera_pin_audit.json").read_text(encoding="utf-8"))

    def test_camera_identity_and_candidate_pins(self):
        channels = self.audit["channels"]
        self.assertEqual(
            [(c["camera_id"], c["logical_name"], c["legacy_prefix"],
              c["schematic_prefix"]) for c in channels],
            [(0, "FRONT", "cmos1", "CAM1"), (1, "REAR", "cmos2", "CAM2")])
        pins = [p for c in channels for p in c["pins"]]
        self.assertEqual(len(pins), 28)
        for key in ("port", "ball", "header_pin"):
            self.assertEqual(len({p[key] for p in pins}), len(pins), key)
        for channel in channels:
            prefix = channel["legacy_prefix"]
            expected = {f"{prefix}_data[{i}]": "INPUT" for i in range(8)}
            expected.update({f"{prefix}_{s}": "INPUT" for s in ("pclk", "href", "vsync")})
            expected.update({f"{prefix}_{s}": "INOUT" for s in ("scl", "sda")})
            expected[f"{prefix}_reset"] = "OUTPUT"
            self.assertEqual({p["port"]: p["direction"] for p in channel["pins"]}, expected)
            for pin in channel["pins"]:
                self.assertIn(pin["header_pin"], range(3, 37))
                self.assertRegex(pin["ball"], r"^[A-Z]{1,2}[1-9][0-9]?$")

    def test_existing_pin_conflicts_and_increment(self):
        fdc = (ROOT / "constraints/mes50hp_pins.fdc").read_text()
        current = dict(re.findall(
            r"define_attribute \{p:([^}]+)\} \{PAP_IO_LOC\} \{([^}]+)\}", fdc))
        self.assertEqual(len(current), 79)
        new_pins = []
        for channel in self.audit["channels"]:
            for pin in channel["pins"]:
                if pin["port"] in current:
                    self.assertTrue(pin["port"].endswith("_reset"))
                    self.assertEqual(current[pin["port"]], pin["ball"])
                else:
                    self.assertNotIn(pin["ball"], current.values())
                    new_pins.append(pin)
        self.assertEqual(len(new_pins), 26)

    def test_audit_does_not_approve_or_enter_build(self):
        self.assertEqual(self.audit["scope"], "AUDIT_ONLY_NOT_ACTIVE_CONSTRAINTS")
        self.assertEqual(self.audit["connector_orientation"], "NOT_VERIFIED")
        self.assertIsNone(self.audit["electrical_review"]["approved_io_standard"])
        for field in ("approved_pclk_period_ns", "approved_input_delay_min_ns",
                      "approved_input_delay_max_ns"):
            self.assertIsNone(self.audit["timing_review"][field])
        self.assertFalse(self.audit["timing_review"]["dedicated_clock_route_override_approved"])
        self.assertEqual({item["id"] for item in self.audit["open_items"]}, {
            "IO_LEVELS", "PCLK_ROUTING", "DVP_TIMING", "POLARITY",
            "STARTUP_DECLARATIONS", "CONTROL_AND_OBSERVABILITY", "CONNECTOR_ORIENTATION"})
        self.assertTrue(all(item["status"] == "OPEN" for item in self.audit["open_items"]))
        for reference in self.audit["references"]:
            self.assertRegex(reference["sha256"], r"^[0-9A-F]{64}$")
        for path in (ROOT / "project").glob("*.json"):
            config = json.loads(path.read_text(encoding="utf-8-sig"))
            for entry in config["sources"] + config["constraints"]:
                self.assertNotIn("board_camera_pin_audit", entry)
                self.assertNotIn("BaiduNetdiskDownload", entry)
                self.assertNotIn("FPGA_V3.1", entry)


if __name__ == "__main__":
    unittest.main(verbosity=2)
