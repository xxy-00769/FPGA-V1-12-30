"""Packaging/CDC structure checks, not a replacement for watchdog HDL tests."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class WatchdogTests(unittest.TestCase):
    def test_isolated_project(self):
        config = json.loads((ROOT / "project/watchdog.json").read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(config["part"], baseline["part"])
        self.assertEqual(config["top"], "camera_stream_watchdog")
        self.assertEqual(config["constraints"], [])
        self.assertEqual(config["sources"], [
            "rtl/clock_reset/reset_sync.v", "rtl/cdc/cdc_bit_sync.v",
            "rtl/capture/camera_stream_watchdog.v",
        ])
        for path in config["sources"]:
            self.assertTrue((ROOT / path).is_file())
        self.assertNotIn("rtl/capture/camera_stream_watchdog.v", baseline["sources"])
        self.assertNotIn("camera_stream_watchdog",
                         (ROOT / "rtl/board/dual_camera_top.v").read_text())

    def test_explicit_budgets_and_handshakes(self):
        text = (ROOT / "rtl/capture/camera_stream_watchdog.v").read_text()
        self.assertEqual(text.count("cdc_bit_sync "), 4)
        self.assertEqual(text.count("reset_sync "), 1)
        for token in ("input wire [31:0] pclk_timeout_cycles",
                      "input wire [31:0] frame_timeout_cycles",
                      "frame_done && frame_good", "pclk_qualified",
                      "frame_qualified", "pclk_request == pclk_ack_ctrl",
                      "frame_request == frame_ack_ctrl", "activity_expired",
                      "32'hffffffff"):
            self.assertIn(token, text)
        self.assertNotIn("parameter", text)
        self.assertNotIn("camera_capture_ctrl ", text)
        self.assertNotIn("camera_dvp_rx ", text)

    def test_suite_and_coverage(self):
        for name in ("scripts/build.ps1", "scripts/setup_modelsim.ps1"):
            text = (ROOT / name).read_text()
            self.assertRegex(text, r"\[ValidateSet\([^\r\n)]*'Watchdog'[^\r\n)]*\)\]\[string\]\$(Target|Suite)\b")
            self.assertIn("= 'Baseline'", text)
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        for token in ("PASS camera_watchdog_case_0", "PASS camera_watchdog_case_1",
                      "PASS camera_watchdog_limits", "PASS camera_watchdog_isolation",
                      "PASS camera_watchdog_tb"):
            self.assertIn(token, setup)
        bench = (ROOT / "sim/camera_watchdog_tb.v").read_text()
        for token in ("camera_dvp_rx #(", "camera_capture_ctrl control",
                      "HALF_PERIOD(11)", "always #3", "69999", "70000",
                      "pclk_budget=1", "frame_budget=0", "verdict(0)",
                      "old in-flight", "held pre-timeout verdict",
                      "watchdog_timer_check"):
            self.assertIn(token, bench)
        for token in ("force ", "watchdog.pclk_age", "watchdog.frame_request"):
            self.assertNotIn(token, bench)


if __name__ == "__main__":
    unittest.main(verbosity=2)
