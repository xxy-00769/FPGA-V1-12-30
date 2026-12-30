"""Entry/boundary checks; behavior is asserted in the RTL benches."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class DdrBurstTests(unittest.TestCase):
    def test_isolated_build_and_board_boundary(self):
        cfg = json.loads((ROOT / "project/ddr_burst.json").read_text())
        board = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(cfg["top"], "ddr_native_burst")
        self.assertEqual(cfg["part"], board["part"])
        self.assertEqual(cfg["sources"], ["rtl/memory/ddr_native_burst.v"])
        self.assertEqual(cfg["constraints"], [])
        self.assertFalse(set(cfg["sources"]) & set(board["sources"]))
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertIn("'DdrBurst' { 'project/ddr_burst.json' }", build)
        self.assertIn("$Target -eq 'DdrBurst' -and $Stage -eq 'Map'", build)
        top = (ROOT / "rtl/board/dual_camera_top.v").read_text()
        for blocked in (".axi_awvalid(1'b0)", ".axi_arvalid(1'b0)"):
            self.assertIn(blocked, top)
        for isolated in ("ddr_native_burst", "ddr_readback_probe"):
            self.assertNotIn(isolated, top)

    def test_behavior_and_probe_are_not_ddr_model_runs(self):
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        body = compile_do.split('elseif {$simulation_suite eq "DdrBurst"} {',
                                1)[1].split("} else", 1)[0]
        self.assertIn("rtl memory ddr_native_burst.v", body)
        self.assertIn("rtl memory ddr_readback_probe.v", body)
        self.assertIn("testbench ddr_readback_probe_tb.v", body)
        self.assertNotIn("vendor", body)
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        for marker in ("ddr_burst_protocol_fault", "ddr_burst_link_loss_and_reset",
                       "ddr_probe_patterns_and_revocation", "ddr_probe_corruption",
                       "ddr_probe_timeout", "ddr_native_burst_tb"):
            self.assertIn("PASS " + marker, setup)
        self.assertIn("ddr_simulation = 'NOT_RUN'", setup)

    def test_baseline_timing_runner_stops_before_bitstream(self):
        run = (ROOT / "scripts/check_baseline_timing.ps1").read_text()
        tcl = (ROOT / "scripts/baseline_timing.tcl").read_text()
        self.assertIn("-Target Baseline -Stage Map", run)
        self.assertIn("timing_signoff = 'NOT_EVALUATED'", run)
        self.assertIn("bitstream_generated = $false", run)
        self.assertIn("\npnr\n", tcl)
        self.assertIn("\nreport_timing\n", tcl)
        for command in ("gen_bit_stream", "program_device", "set_false_path",
                        "set_clock_groups"):
            self.assertNotIn(command, run + tcl)


if __name__ == "__main__":
    unittest.main()
