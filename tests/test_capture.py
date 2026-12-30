"""S2.1 packaging checks, separate from camera_capture_tb HDL simulation."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class CaptureTests(unittest.TestCase):
    def test_isolated_capture_project(self):
        baseline = json.loads((ROOT / "project/project.json").read_text())
        capture = json.loads((ROOT / "project/capture.json").read_text())
        self.assertEqual(capture["part"], baseline["part"])
        self.assertEqual(capture["top"], "camera_dvp_rx")
        self.assertEqual(capture["sources"], ["rtl/capture/camera_dvp_rx.v"])
        self.assertEqual(capture["constraints"], [])
        self.assertNotIn("rtl/capture/camera_dvp_rx.v", baseline["sources"])
        for relative in capture["sources"]:
            path = (ROOT / relative).resolve()
            self.assertTrue(path.is_relative_to(ROOT))
            self.assertTrue(path.is_file())

    def test_board_remains_inactive(self):
        top = (ROOT / "rtl/board/dual_camera_top.v").read_text()
        for port in ("cmos1_reset", "cmos2_reset", "rstn_out"):
            self.assertIn(f"assign {port} = 1'b0;", top)
        self.assertNotIn("camera_dvp_rx", top)

    def test_single_clock_no_vendor_dependency(self):
        module = (ROOT / "rtl/capture/camera_dvp_rx.v").read_text()
        self.assertIn("always @(posedge pclk or negedge reset_n)", module)
        for name in ("GTP_", "FPGA_V3.1", "DDR3_50H", "pixel_clk"):
            self.assertNotIn(name, module)

    def test_capture_suite_selectable(self):
        wrapper = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        self.assertRegex(wrapper, r"\[ValidateSet\([^\r\n)]*'Capture'[^\r\n)]*\)\]\[string\]\$Suite\b")
        self.assertIn("-Target $Suite", wrapper)
        self.assertIn("PASS camera_capture_tb", wrapper)
        self.assertIn("PASS reset_cdc_tb", wrapper)
        bench = (ROOT / "sim/camera_capture_tb.v").read_text()
        self.assertIn(".HALF_PERIOD(7)", bench)
        self.assertIn(".START_DELAY(37)", bench)
        self.assertIn(".WIDTH(1280), .HEIGHT(720)", bench)


if __name__ == "__main__":
    unittest.main(verbosity=2)
