"""Check diagnostic target isolation and the intended hardware/model dependencies."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class CameraStatsTests(unittest.TestCase):
    def test_offline_front_stats_probe_does_not_bind_camera_data_or_mask_paths(self):
        probe = json.loads((ROOT / "project/camera_front_stats_probe.json").read_text())
        module = json.loads((ROOT / "project/camera_stats.json").read_text())
        self.assertEqual(probe["part"], module["part"])
        self.assertTrue(set(module["sources"]) <= set(probe["sources"]))
        self.assertNotIn(probe["sources"][-1],
                         json.loads((ROOT / "project/project.json").read_text())["sources"])
        fdc = (ROOT / probe["constraints"][0]).read_text()
        locations = {line.split("{")[1].split("}")[0]: line.split("{")[3].split("}")[0]
                     for line in fdc.splitlines() if "{PAP_IO_LOC}" in line}
        self.assertEqual(locations, {"p:sys_clk": "P20", "p:cmos1_pclk": "T12", "p:probe_led": "B2"})
        self.assertEqual(fdc.count("{PAP_CLOCK_DEDICATED_ROUTE} {TRUE}"), 4)
        self.assertNotRegex(fdc, r"(?m)^\s*(set_false_path|set_clock_groups|set_input_delay|set_output_delay)\b")
        bench = (ROOT / "sim/camera_front_stats_probe_tb.v").read_text()
        self.assertIn("{dut.snapshot_good, dut.snapshot_bad} !== expected", bench)
        self.assertIn("running = 0;", bench)

    def test_separate_non_board_target(self):
        target = json.loads((ROOT / "project/camera_stats.json").read_text())
        board = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(target["top"], "camera_stats_snapshot")
        self.assertEqual(target["part"], board["part"])
        self.assertEqual(target["constraints"], [])
        source = "rtl/diagnostics/camera_stats_snapshot.v"
        self.assertIn(source, target["sources"])
        self.assertNotIn(source, board["sources"])
        self.assertNotIn("camera_stats_snapshot",
                         (ROOT / "rtl/board/dual_camera_top.v").read_text())
        self.assertIn("$Target -eq 'CameraStats' -and $Stage -eq 'Map'",
                      (ROOT / "scripts/build.ps1").read_text())

    def test_uses_snapshotted_vendor_ram_and_real_dvp_in_sim(self):
        script = (ROOT / "project/modelsim.tcl").read_text()
        self.assertRegex(script, r'simulation_suite in \{[^}]*\bCameraStats\b[^}]*\} && !\$full_library')
        self.assertIn("vendor event_fifo GTP_DRM18K.v", script)
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        branch = compile_do.split('elseif {$simulation_suite eq "CameraStats"} {', 1)[1]
        self.assertIn("project inputs.tcl", branch.split("} elseif", 1)[0])
        self.assertIn("rtl capture camera_dvp_rx.v", branch.split("} elseif", 1)[0])
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        for stem in ("frames", "clock", "reset"):
            for camera in range(2):
                self.assertIn(f"PASS camera_stats_{stem}_{camera}", setup)
        self.assertIn("PASS camera_stats_snapshot_tb", setup)

    def test_cam0_diagnostic_only_reuses_one_frontend_and_snapshot(self):
        board = json.loads((ROOT / "project/project.json").read_text())
        target = json.loads((ROOT / "project/cam0_diagnostic.json").read_text())
        self.assertEqual(target["top"], "camera_capture_diagnostic")
        self.assertEqual(target["part"], board["part"])
        self.assertEqual(target["constraints"], [])
        sources = set(target["sources"])
        components = set()
        for name in ("frontend", "camera_stats"):
            components.update(json.loads((ROOT / f"project/{name}.json").read_text())["sources"])
        wrapper = "rtl/diagnostics/camera_capture_diagnostic.v"
        self.assertEqual(sources, components | {wrapper})
        self.assertNotIn(wrapper, board["sources"])
        rtl = (ROOT / wrapper).read_text()
        self.assertEqual(rtl.count("camera_frontend #("), 1)
        self.assertEqual(rtl.count(".good_frames(good_frames), .bad_frames(bad_frames)"), 2)
        self.assertIn(".pclk_reset_n(pclk_reset_n),", rtl)
        self.assertIn(".ctrl_reset_n(ctrl_reset_n), .pclk_reset_n(pclk_reset_n)", rtl)
        stat = (ROOT / "rtl/diagnostics/camera_stats_snapshot.v").read_text()
        self.assertNotIn("reset_sync ", stat)
        self.assertIn("$Target -eq 'Cam0Diagnostic' -and $Stage -eq 'Map'",
                      (ROOT / "scripts/build.ps1").read_text())
        sim = (ROOT / "project/modelsim.tcl").read_text()
        self.assertRegex(sim, r'simulation_suite in \{[^}]*\bCam0Diagnostic\b[^}]*\} && !\$full_library')
