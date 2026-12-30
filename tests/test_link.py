"""Testbench linkage packaging checks, not HDL/board/CDC signoff."""
import json
from pathlib import Path
import shutil
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]


class LinkTests(unittest.TestCase):
    def test_compile_packaging_is_not_aggregate_hardware(self):
        config = json.loads((ROOT / "project/camera_link.json").read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(config["part"], baseline["part"])
        self.assertEqual(config["top"], "camera_ov5640_init")
        self.assertEqual(config["constraints"], [])
        self.assertEqual(len(config["sources"]), 9)
        for path in config["sources"]:
            self.assertTrue((ROOT / path).is_file())
            self.assertTrue(path.startswith("rtl/"))
        self.assertNotIn("camera_link", (ROOT / "rtl/board/dual_camera_top.v").read_text())
        shell = shutil.which("pwsh") or shutil.which("powershell")
        self.assertIsNotNone(shell)
        for stage in ("Synthesize", "Map"):
            result = subprocess.run([
                shell, "-NoProfile", "-File", str(ROOT / "scripts/build.ps1"),
                "-Target", "CameraLink", "-Stage", stage,
            ], capture_output=True, text=True, encoding="utf-8", errors="replace")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("supports Compile only", result.stdout + result.stderr)

    def test_real_chain_and_coverage(self):
        text = (ROOT / "sim/camera_link_tb.v").read_text()
        for token in ("camera_startup_ctrl #(", "camera_ov5640_init #(",
                      "ov5640_sccb_model #(", "camera_capture_ctrl control",
                      "camera_dvp_rx #(", "camera_stream_watchdog watchdog",
                      ".reset_n(sensor_reset_n)", ".configured(capture_allowed)",
                      "monitor_request && capture_request && capture_allowed",
                      "model_reads != 43", "model_writes != 257", "HALF_PERIOD(5500)",
                      "front.ignore_tail", "clock_running[0]=0", "front_error != 5",
                      "rear_error != 3", "wait (configured[0])",
                      "check_front_continuous", "check_rear_continuous"):
            self.assertIn(token, text)
        for token in ("force ", "initializer.state", "control.state",
                      "watchdog.pclk_age", "sensor.registers", "configured=1"):
            self.assertNotIn(token, text)

    def test_explicit_suite_and_markers(self):
        for name in ("scripts/build.ps1", "scripts/setup_modelsim.ps1"):
            text = (ROOT / name).read_text()
            self.assertRegex(text, r"\[ValidateSet\([^\r\n)]*'CameraLink'[^\r\n)]*\)\]\[string\]\$(Target|Suite)\b")
            self.assertIn("= 'Baseline'", text)
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        for suffix in ("staggered", "revoke", "clock_restart", "startup_loss",
                       "reset_recovery", "failure_isolation", "case_0", "case_1", "tb"):
            self.assertIn("PASS camera_link_" + suffix, setup)
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        self.assertIn('simulation_suite eq "CameraLink"', compile_do)
        self.assertIn("testbench camera_link_tb.v", compile_do)


if __name__ == "__main__":
    unittest.main(verbosity=2)
