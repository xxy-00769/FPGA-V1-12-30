"""S2.3b packaging checks; protocol and DVP checks run in HDL simulation."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class ControlTests(unittest.TestCase):
    def test_project_isolation(self):
        config = json.loads((ROOT / "project/control.json").read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(config["part"], baseline["part"])
        self.assertEqual(config["top"], "camera_capture_ctrl")
        self.assertEqual(config["constraints"], [])
        self.assertEqual(config["sources"], [
            "rtl/clock_reset/reset_sync.v", "rtl/cdc/cdc_bit_sync.v",
            "rtl/capture/camera_capture_ctrl.v",
        ])
        for path in config["sources"]:
            self.assertTrue((ROOT / path).is_file())
        self.assertNotIn("rtl/capture/camera_capture_ctrl.v", baseline["sources"])
        self.assertNotIn("camera_capture_ctrl",
                         (ROOT / "rtl/board/dual_camera_top.v").read_text())

    def test_reset_and_persistent_stop_handshake(self):
        text = (ROOT / "rtl/capture/camera_capture_ctrl.v").read_text()
        self.assertEqual(text.count("cdc_bit_sync "), 3)
        self.assertEqual(text.count("reset_sync "), 1)
        self.assertIn(".async_reset_n(reset_n)", text)
        self.assertNotIn(".async_reset_n(configured", text)
        self.assertIn("STOP_HIGH", text)
        self.assertIn("STOP_LOW", text)
        self.assertIn("stop_pclk && !grant_pclk", text)
        self.assertIn("!configured || !capture_request", text)
        self.assertNotIn("posedge capture_request", text)
        self.assertNotIn("camera_dvp_rx", text)

    def test_suite_and_real_receiver_coverage(self):
        for name in ("scripts/build.ps1", "scripts/setup_modelsim.ps1"):
            text = (ROOT / name).read_text()
            self.assertRegex(text, r"\[ValidateSet\([^\r\n)]*'Control'[^\r\n)]*\)\]\[string\]\$(Target|Suite)\b")
            self.assertIn("= 'Baseline'", text)
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        self.assertIn("PASS camera_control_case_$_", setup)
        self.assertIn("PASS camera_control_tb", setup)
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        self.assertIn('simulation_suite eq "Control"', compile_do)
        self.assertIn("capture camera_capture_ctrl.v", compile_do)
        bench = (ROOT / "sim/camera_control_tb.v").read_text()
        for token in ("camera_dvp_rx #(", "HALF_PERIOD(11)", "HALF_PERIOD(3)",
                      "clock_running = 0", "check_abort", "ignore_tail",
                      "edge_number<=3", "repeat (40)", "which<=1"):
            self.assertIn(token, bench)
        for token in ("force ", "control.state", "receiver.opened"):
            self.assertNotIn(token, bench)


if __name__ == "__main__":
    unittest.main(verbosity=2)
