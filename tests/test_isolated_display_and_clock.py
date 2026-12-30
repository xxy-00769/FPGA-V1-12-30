"""Keep the route probes and display client outside the shipping board target."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class IsolatedDisplayAndClockTests(unittest.TestCase):
    def test_probes_require_dedicated_routes_and_never_run_bit_generation(self):
        board = json.loads((ROOT / "project/project.json").read_text())
        for name, clock in (("camera_clock_probe", "GTP_CLKBUFG rear_buf"),
                            ("camera_clock_region_probe", "GTP_CLKBUFR rear_buf"),
                            ("camera_clock_io_probe", "GTP_IOCLKBUF rear_io_buf")):
            with self.subTest(name=name):
                p = json.loads((ROOT / f"project/{name}.json").read_text())
                self.assertEqual(p["part"], board["part"])
                self.assertEqual(p["sources"], [f"rtl/diagnostics/{name}.v"])
                self.assertFalse(set(p["sources"]) & set(board["sources"]))
                self.assertFalse(set(p["constraints"]) & set(board["constraints"]))
                self.assertIn(clock, (ROOT / p["sources"][0]).read_text())
        fdc = (ROOT / "constraints/diagnostics/camera_clock_probe.fdc").read_text()
        for port, pin in (("cmos1_pclk", "T12"), ("cmos2_pclk", "W6")):
            self.assertIn(f"{{p:{port}}} {{PAP_IO_LOC}} {{{pin}}}", fdc)
            self.assertIn(f"{{n:{port}}} {{PAP_CLOCK_DEDICATED_ROUTE}} {{TRUE}}", fdc)
        self.assertNotIn("{FALSE}", fdc)
        bridge_fdc = (ROOT / "constraints/diagnostics/camera_clock_io_probe.fdc").read_text()
        for net in ("rear_io_clk", "rear_div_clk"):
            self.assertIn(f"{{n:{net}}} {{PAP_CLOCK_DEDICATED_ROUTE}} {{TRUE}}", bridge_fdc)
        self.assertNotIn("{FALSE}", bridge_fdc)
        route = (ROOT / "project/camera_clock_probe_route.tcl").read_text()
        self.assertEqual(route.splitlines()[-3:], ["pnr", 'puts "FPGA_V1_PROBE_ROUTE_COMPLETE"', "exit"])

    def test_front_only_probe_has_no_other_board_interface(self):
        project = json.loads((ROOT / "project/camera_front_clock_probe.json").read_text())
        self.assertEqual(project["top"], "camera_front_clock_probe")
        self.assertEqual(project["sources"], ["rtl/diagnostics/camera_front_clock_probe.v"])
        self.assertEqual(project["constraints"], ["constraints/diagnostics/camera_front_clock_probe.fdc"])
        sources = (ROOT / project["sources"][0]).read_text()
        fdc = (ROOT / project["constraints"][0]).read_text()
        self.assertIn("GTP_CLKBUFG front_buf", sources)
        self.assertIn("{p:cmos1_pclk} {PAP_IO_LOC} {T12}", fdc)
        self.assertIn("{n:cmos1_pclk} {PAP_CLOCK_DEDICATED_ROUTE} {TRUE}", fdc)
        for signal in ("cmos2", "W6", "mem_", "rstn_out", "{FALSE}"):
            self.assertNotIn(signal, sources + fdc)

    def test_read_client_suite_separate_from_board(self):
        row = json.loads((ROOT / "project/row_read.json").read_text())
        board = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(row["top"], "frame_row_reader")
        self.assertEqual(row["part"], board["part"])
        self.assertFalse(set(row["sources"]) & set(board["sources"]))
        self.assertEqual(row["constraints"], [])
        self.assertIn("$Target -eq 'RowRead' -and $Stage -eq 'Map'",
                      (ROOT / "scripts/build.ps1").read_text())
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        block = compile_do.split('elseif {$simulation_suite eq "RowRead"}', 1)[1]
        block = block.split("} else", 1)[0]
        self.assertIn("rtl memory ddr_native_burst.v", block)
        self.assertIn("testbench frame_row_reader_tb.v", block)
        self.assertNotIn("vendor", block)

    def test_line_slot_compiles_unmodified_dual_clock_ram(self):
        box = json.loads((ROOT / "project/row_mailbox.json").read_text())
        board = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(box["top"], "display_row_mailbox")
        self.assertEqual(box["part"], board["part"])
        self.assertEqual(set(box["sources"]) & set(board["sources"]),
                         {"rtl/clock_reset/reset_sync.v", "rtl/cdc/cdc_bit_sync.v"})
        self.assertEqual(box["constraints"], [])
        self.assertIn("$Target -eq 'RowMailbox' -and $Stage -eq 'Map'",
                      (ROOT / "scripts/build.ps1").read_text())
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        block = compile_do.split('elseif {$simulation_suite eq "RowMailbox"}', 1)[1]
        block = block.split("} else", 1)[0]
        self.assertIn("vendor event_fifo ipml_sdpram_v1_13_event_fifo.v", block)
        self.assertIn("testbench display_row_mailbox_tb.v", block)
        self.assertNotIn("DDR3_50H", block)

    def test_video_core_reuses_rtl_without_board_or_ddr_phy(self):
        board = json.loads((ROOT / "project/project.json").read_text())
        core = json.loads((ROOT / "project/video_core.json").read_text())
        self.assertEqual(core["top"], "dual_camera_video_core")
        self.assertEqual(core["part"], board["part"])
        self.assertEqual(core["constraints"], [])
        self.assertTrue(all((ROOT / path).is_file() for path in core["sources"]))
        for unit in ("frame_store", "row_read", "row_mailbox"):
            standalone = json.loads((ROOT / f"project/{unit}.json").read_text())
            self.assertLessEqual(set(standalone["sources"]), set(core["sources"]))
        self.assertEqual(set(core["sources"]) & set(board["sources"]),
                         {"rtl/clock_reset/reset_sync.v", "rtl/cdc/cdc_bit_sync.v"})
        self.assertIn("$Target -eq 'VideoCore' -and $Stage -eq 'Map'",
                      (ROOT / "scripts/build.ps1").read_text())
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        self.assertIn("'VideoCore' { 'dual_camera_video_core_tb' }", setup)
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        block = compile_do.split('elseif {$simulation_suite eq "VideoCore"}', 1)[1]
        block = block.split("} else", 1)[0]
        self.assertIn("project inputs.tcl", block)
        self.assertIn("testbench dual_camera_video_core_tb.v", block)
        self.assertNotIn("DDR3_50H", block)

    def test_cam0_720p_synthesis_is_opt_in_and_uses_tested_raster(self):
        build = (ROOT / "scripts/build.ps1").read_text()
        tcl = (ROOT / "project/build.tcl").read_text()
        self.assertIn("$Cam0Only720p -and ($Target -ne 'VideoCore' -or $Stage -ne 'Synthesize')", build)
        self.assertIn("defined_parameters=$definedParameters", build)
        expected = (("ENABLE_CAM1", 0), ("FRAME_WIDTH", 1280), ("FRAME_HEIGHT", 720),
                    ("H_ACTIVE", 1280), ("H_FRONT", 110), ("H_SYNC", 40), ("H_BACK", 220),
                    ("V_ACTIVE", 720), ("V_FRONT", 5), ("V_SYNC", 5), ("V_BACK", 20))
        block = build.split("if ($Cam0Only720p) {", 1)[1].split("}", 1)[0]
        for name, value in expected:
            self.assertIn(f"'{name}', {value}", block)
        self.assertIn("lappend compile_args -defined_parameters $defined_parameters", tcl)
        self.assertIn("if (!$frontLane -or !$frontBank -or $rearLogic)", build)

    def test_hdmi_pattern_is_internal_and_reuses_the_raster(self):
        board = json.loads((ROOT / "project/project.json").read_text())
        pattern = json.loads((ROOT / "project/hdmi_pattern.json").read_text())
        self.assertEqual(pattern["top"], "hdmi_test_pattern")
        self.assertEqual(pattern["part"], board["part"])
        self.assertEqual(pattern["sources"], [
            "rtl/clock_reset/reset_sync.v",
            "rtl/display/video_scan_timing.v",
            "rtl/display/hdmi_test_pattern.v",
        ])
        self.assertEqual(set(pattern["sources"]) & set(board["sources"]),
                         {"rtl/clock_reset/reset_sync.v"})
        self.assertEqual(pattern["constraints"], [])
        self.assertIn("$Target -eq 'HdmiPattern' -and $Stage -eq 'Map'",
                      (ROOT / "scripts/build.ps1").read_text())
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        block = compile_do.split('elseif {$simulation_suite eq "HdmiPattern"}', 1)[1]
        block = block.split("} else", 1)[0]
        self.assertIn("project inputs.tcl", block)
        self.assertIn("testbench hdmi_test_pattern_tb.v", block)
