"""Verify the isolated frame-store build and real FIFO simulation wiring."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class FrameStoreTests(unittest.TestCase):
    def test_frame_store_stays_off_board_target(self):
        board = json.loads((ROOT / "project/project.json").read_text())
        store = json.loads((ROOT / "project/frame_store.json").read_text())
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertEqual(store["top"], "dual_camera_frame_store")
        self.assertEqual(store["part"], board["part"])
        self.assertEqual(store["constraints"], [])
        self.assertFalse(set(store["sources"]) & set(board["sources"]))
        self.assertTrue(all((ROOT / path).is_file() for path in store["sources"]))
        self.assertIn("'FrameStore' { 'project/frame_store.json' }", build)
        self.assertIn("$Target -eq 'FrameStore' -and $Stage -eq 'Map'", build)

    def test_store_suite_uses_real_event_and_native_user_rtl(self):
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        tcl = (ROOT / "project/modelsim.tcl").read_text()
        self.assertIn("'FrameStore' { 'dual_camera_frame_store_tb' }", setup)
        compile_block = compile_do.split('in {EventCdc FrameStore}', 1)[1]
        compile_block = compile_block.split('elseif {$simulation_suite eq "DdrBurst"}', 1)[0]
        for source in ("rtl capture camera_dvp_rx", "rtl capture camera_event_cdc",
                       "vendor event_fifo ipml_fifo_v1_14_event_fifo",
                       "rtl memory ddr_native_burst", "rtl memory dual_camera_frame_store",
                       "testbench dual_camera_frame_store_tb"):
            self.assertIn(f"{source}.v", compile_block)
        self.assertNotIn("DDR3_50H", compile_block)
        self.assertRegex(tcl, r'simulation_suite in \{[^}]*\bFrameStore\b[^}]*\} && !\$full_library')
