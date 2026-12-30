"""Exercise the probe path checks without requiring a PDS install."""
from pathlib import Path
import sys
import unittest


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from audit_cam0_stats_timing import audit_paths, expected_paths


def fixture(check):
    fields = ("Start Point", "End Point", "Launch Clock", "Capture Clock")
    return [dict(zip(fields, key)) | {
        "Slack": "0.400", "Exception": None, "Data delay": "0.500", "Route delay": "0.300",
    } for key in expected_paths(check)]


class Cam0StatsTimingAuditTests(unittest.TestCase):
    def test_covers_distinct_data_and_reset_paths(self):
        self.assertEqual(len(audit_paths(fixture("setup"), "setup")), 8)
        self.assertEqual(len(audit_paths(fixture("removal"), "removal")), 10)

    def test_rejects_missing_stage_and_wrong_ram_domain(self):
        with self.assertRaisesRegex(ValueError, "Missing setup path"):
            audit_paths(fixture("setup")[1:], "setup")
        rows = fixture("recovery")
        rows[-1]["Capture Clock"] = "stats_pclk"
        with self.assertRaisesRegex(ValueError, "cross-domain path"):
            audit_paths(rows, "recovery")

    def test_rejects_timing_exception_violation_and_duplicate(self):
        for field, value in (("Exception", "false_path"), ("Slack", "-0.1"), ("Slack", "nan")):
            with self.subTest(field=field, value=value):
                rows = fixture("hold")
                rows[0][field] = value
                with self.assertRaisesRegex(ValueError, "Unusable trial path"):
                    audit_paths(rows, "hold")
        rows = fixture("hold")
        with self.assertRaisesRegex(ValueError, "Duplicate path"):
            audit_paths([*rows, rows[0]], "hold")
