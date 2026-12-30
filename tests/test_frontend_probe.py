"""Probe wiring/window checks, not snapshots, CDC signoff or a board test."""
import json
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]


class FrontendProbeTests(unittest.TestCase):
    def test_isolated_project_normal_io(self):
        config = json.loads((ROOT / "project/frontend_probe.json").read_text())
        frontend = json.loads((ROOT / "project/frontend.json").read_text())
        self.assertEqual(config["top"], "camera_frontend_probe")
        self.assertEqual(config["part"], frontend["part"])
        self.assertEqual(config["constraints"], [])
        self.assertEqual(config["sources"], frontend["sources"] + [
            "rtl/capture/camera_frontend_probe.v"])
        for path in config["sources"]:
            self.assertTrue((ROOT / path).resolve().is_relative_to(ROOT))
            self.assertTrue((ROOT / path).is_file())
        self.assertFalse(config.get("disable_io_insertion", False))
        board = (ROOT / "rtl/board/dual_camera_top.v").read_text()
        self.assertNotIn("camera_frontend_probe", board)
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertNotIn("rtl/capture/camera_frontend_probe.v", baseline["sources"])

    def test_all_frontend_ports_and_parameters_preserved(self):
        text = (ROOT / "rtl/capture/camera_frontend_probe.v").read_text()
        match = re.search(r"\)\s+frontend\s*\((.*?)\n    \);", text, re.S)
        self.assertIsNotNone(match)
        pairs = re.findall(r"\.(\w+)\((\w+)\)", match[1])
        actual = dict(pairs)
        header = (ROOT / "rtl/capture/camera_frontend.v").read_text().split(");", 1)[0]
        ports = re.findall(r"\b(?:input|output|inout)\s+(?:wire|reg)\s+"
                           r"(?:\[[^]]+\]\s+)?(\w+)", header)
        self.assertEqual(len(pairs), len(actual))
        self.assertEqual(actual, {name: name for name in ports})
        for name in ("CLOCK_HZ", "SCCB_HZ", "WAIT_TICKS", "ROTATE_180",
                     "FRAME_WIDTH", "FRAME_HEIGHT", "VSYNC_ACTIVE_HIGH",
                     "HREF_ACTIVE_HIGH", "OFFICE_WB", "LIMIT_GAIN"):
            self.assertIn(f".{name}({name})", text)
        for name in ("OFFICE_WB", "LIMIT_GAIN"):
            self.assertIn(f"parameter {name} = 0", text)
        self.assertEqual(text.count("always @*"), 2)
        for token in ("posedge", "negedge", "cdc_bit_sync ", "reset_sync ",
                      "assign ", "initial begin"):
            self.assertNotIn(token, text)

    def test_exact_separate_domain_bank_layout(self):
        text = (ROOT / "rtl/capture/camera_frontend_probe.v").read_text()
        compact = re.sub(r"\s+", "", text)
        ctrl = [
            "{14'd0,sensor_reset_n,stream_healthy,frame_timeout,pclk_timeout,"
            "frame_seen,pclk_seen,frame_progress,pclk_progress,budget_error,"
            "monitor_active,capture_stopped,capture_allowed,failed,configured,"
            "identified,init_busy,start_ready,startup_ready}",
            "{confirmation_id,sensor_id}",
            "{10'd0,last_timeout,last_nacks,error_stage,init_phase,startup_phase,init_error}",
            "{16'd0,last_register}",
            "{8'd0,compare_mask,observed_value,expected_value}",
            "pclk_timeout_count", "frame_timeout_count",
        ]
        pixel = [
            "{18'd0,result_errors,frame_good,frame_done,frame_start,pixel_valid,"
            "capture_enable,pclk_reset_n}",
            "{16'd0,pixel_data}", "{pixel_y,pixel_x}", "frame_id",
            "result_frame_id", "good_frames", "bad_frames",
        ]
        for domain, expressions in (("ctrl", ctrl), ("pixel", pixel)):
            body = re.search(r"case\(" + domain + r"_word_select\)(.*?)endcase",
                             compact)[1]
            expected = "".join(f"{i}:{domain}_word={value};"
                               for i, value in enumerate(expressions))
            self.assertEqual(body, expected + f"default:{domain}_word=0;")

    def test_dual_observation_scoreboard_and_fault_coverage(self):
        tb = (ROOT / "sim/camera_frontend_probe_tb.v").read_text()
        for token in ("camera_probe_case front", ".CASE_ID(1)",
                      "3500 : 5500", "CASE_ID*137", ".ROTATE_180(CASE_ID == 1)",
                      ".VSYNC_ACTIVE_HIGH(ACTIVE_HIGH)", "camera_frontend_probe #(",
                      "EXPECTED_READS = 43 + (OFFICE_WB ? 7 : 0) + (LIMIT_GAIN ? 2 : 0)",
                      "EXPECTED_WRITES = 257 + (OFFICE_WB ? 10 : 0)",
                      "model_reads !== EXPECTED_READS", "model_writes !== EXPECTED_WRITES",
                      ".OFFICE_WB(1)) office_front", ".LIMIT_GAIN(1)) limited_rear",
                      ".front_finished(iq_finished[0])", "wait (&finished && &iq_finished)",
                      "pixel/coordinate/frame bank mismatch",
                      "result banks mismatch", "statistics banks mismatch",
                      "other-channel fault disturbed healthy stream",
                      "wait (both_streams_ready)", ".both_streams_ready(&stream_ready)",
                      "for (n=0;n<8;n=n+1)", "for (k=0;k<8;k=k+1)",
                      "ctrl_select=0", "pixel_select=0",
                      "camera_probe_clock_restart", "camera_probe_budget",
                      "camera_probe_startup_loss", "camera_probe_reset"):
            self.assertIn(token, tb)
        for token in ("force ", "dut.frontend.", ".frontend.initializer"):
            self.assertNotIn(token, tb)

    def test_entries_and_old_guards_remain(self):
        build = (ROOT / "scripts/build.ps1").read_text()
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        self.assertIn("'FrontendProbe' { 'project/frontend_probe.json' }", build)
        self.assertIn("$Target -eq 'Frontend' -and $Stage -eq 'Map'", build)
        self.assertIn("$Target -eq 'CameraLink' -and $Stage -ne 'Compile'", build)
        self.assertIn("'FrontendProbe' { 'camera_frontend_probe_tb' }", setup)
        self.assertIn("Assert-CleanModelsimSummary -Text $text", setup)
        for marker in ("configured_0", "configured_1", "clock_restart", "budget",
                       "startup_loss", "reset", "case_0", "case_1",
                       "iq_0 wb=1 limit=0 writes=267 reads=50",
                       "iq_1 wb=0 limit=1 writes=257 reads=45",
                       "iq_recovery writes=267 reads=50"):
            self.assertIn("PASS camera_probe_" + marker, setup)
        self.assertIn("PASS camera_frontend_probe_tb", setup)
        for name in ("modelsim_compile.do", "modelsim_run.do"):
            self.assertIn('simulation_suite eq "FrontendProbe"',
                          (ROOT / "sim" / name).read_text())
        tcl = (ROOT / "project/build.tcl").read_text()
        self.assertIn("\nsynthesize -ads\n", tcl)
        self.assertNotIn("-disable_io_insertion", tcl)


if __name__ == "__main__":
    unittest.main(verbosity=2)
