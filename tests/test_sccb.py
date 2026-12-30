"""S2.2a packaging checks; pin-level protocol checks live in the HDL testbench."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class SccbTests(unittest.TestCase):
    def test_isolated_project(self):
        sccb = json.loads((ROOT / "project/sccb.json").read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(sccb["part"], baseline["part"])
        self.assertEqual(sccb["top"], "camera_sccb_master")
        self.assertEqual(sccb["sources"], ["rtl/capture/camera_sccb_master.v"])
        self.assertEqual(sccb["constraints"], [])
        self.assertNotIn(sccb["sources"][0], baseline["sources"])
        self.assertNotIn("camera_sccb_master",
                         (ROOT / "rtl/board/dual_camera_top.v").read_text())

    def test_transport_structure(self):
        text = (ROOT / "rtl/capture/camera_sccb_master.v").read_text()
        self.assertIn("assign scl = scl_low ? 1'b0 : 1'bz;", text)
        self.assertIn("assign sda = sda_low ? 1'b0 : 1'bz;", text)
        self.assertEqual(text.count("/* synthesis PAP_ASYNC_REG = 1 */"), 2)
        self.assertIn("$clog2(DIV)", text)
        self.assertIn("$clog2(WAIT_TICKS)", text)
        self.assertIn("ready && request", text)
        for name in ("GTP_", "DDR3_50H", "HALF_RATE"):
            self.assertNotIn(name, text)

    def test_simulation_entry(self):
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        build = (ROOT / "scripts/build.ps1").read_text()
        for text in (setup, build):
            self.assertRegex(text, r"\[ValidateSet\([^\r\n)]*'Sccb'[^\r\n)]*\)\]\[string\]\$(Target|Suite)\b")
            self.assertIn("= 'Baseline'", text)
        self.assertIn("project/sccb.json", build)
        self.assertIn("camera_sccb_tb", setup)
        for marker in ("PASS camera_sccb_source_0", "PASS camera_sccb_source_1",
                       "PASS camera_sccb_wide_0", "PASS camera_sccb_wide_1",
                       "PASS camera_sccb_tb"):
            self.assertIn(marker, setup)
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        self.assertIn('simulation_suite eq "Sccb"', compile_do)
        self.assertIn("capture camera_sccb_master.v", compile_do)
        self.assertIn("testbench camera_sccb_tb.v", compile_do)
        bench = (ROOT / "sim/camera_sccb_tb.v").read_text()
        for name in ("tri1 scl, sda", "sensor_exchange", "expect_start",
                     "expect_stop", "transmit_byte", "receive_byte",
                     "70000", "bus1"):
            self.assertIn(name, bench)


if __name__ == "__main__":
    unittest.main(verbosity=2)
