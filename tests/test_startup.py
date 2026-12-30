"""S2.3a packaging checks, not a replacement for HDL or hardware tests."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class StartupTests(unittest.TestCase):
    def test_isolated_project(self):
        config = json.loads((ROOT / "project/startup.json").read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(config["part"], baseline["part"])
        self.assertEqual(config["top"], "camera_startup_ctrl")
        self.assertEqual(config["sources"], ["rtl/capture/camera_startup_ctrl.v"])
        self.assertEqual(config["constraints"], [])
        self.assertNotIn(config["sources"][0], baseline["sources"])
        self.assertNotIn("camera_startup_ctrl",
                         (ROOT / "rtl/board/dual_camera_top.v").read_text())

    def test_explicit_ready_contract_and_real_waits(self):
        text = (ROOT / "rtl/capture/camera_startup_ctrl.v").read_text()
        for token in ("input wire power_ready", "input wire xclk_ready",
                      "!power_ready || !xclk_ready", "posedge clk or negedge reset_n",
                      "MS_CYCLES * 5", "MS_CYCLES * 20", "$clog2(SCCB_CYCLES)"):
            self.assertIn(token, text)
        for token in ("SIM_FAST", "GTP_", "posedge pclk", "FPGA_V3.1"):
            self.assertNotIn(token, text)

    def test_simulation_entry_and_coverage(self):
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        build = (ROOT / "scripts/build.ps1").read_text()
        for text in (setup, build):
            self.assertRegex(text, r"\[ValidateSet\([^\r\n)]*'Startup'[^\r\n)]*\)\]\[string\]\$(Target|Suite)\b")
            self.assertIn("= 'Baseline'", text)
        self.assertIn("project/startup.json", build)
        self.assertIn("PASS camera_startup_case_$_", setup)
        self.assertIn("PASS camera_startup_tb", setup)
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        self.assertIn('simulation_suite eq "Startup"', compile_do)
        self.assertIn("capture camera_startup_ctrl.v", compile_do)
        self.assertIn("testbench camera_startup_tb.v", compile_do)
        bench = (ROOT / "sim/camera_startup_tb.v").read_text()
        for token in ("CLOCK_HZ(999999)", "CLOCK_HZ(1000)",
                      "stage<=4", "which<=1", "lose_condition(which)",
                      "< 6000000", "< 20000000"):
            self.assertIn(token, bench)
        self.assertNotIn("dut.", bench)


if __name__ == "__main__":
    unittest.main(verbosity=2)
