"""Logos DRM FIFO wrapper contracts; not physical CDC or DDR signoff."""
import hashlib
import json
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]


class EventCdcTests(unittest.TestCase):
    def test_project_isolation_and_vendor_receipt(self):
        config = json.loads((ROOT / "project/event_cdc.json").read_text())
        self.assertEqual(config["top"], "camera_event_cdc")
        self.assertEqual(config["part"], json.loads(
            (ROOT / "project/project.json").read_text())["part"])
        self.assertEqual(config["sources"], [
            "rtl/clock_reset/reset_sync.v", "rtl/cdc/cdc_bit_sync.v",
            "vendor/event_fifo/ipml_sdpram_v1_13_event_fifo.v",
            "vendor/event_fifo/ipml_fifo_ctrl_v1_14_event_fifo.v",
            "vendor/event_fifo/ipml_fifo_v1_14_event_fifo.v",
            "rtl/capture/camera_event_cdc.v"])
        self.assertEqual(config["constraints"], [])
        self.assertFalse(config.get("disable_io_insertion", False))
        receipt = json.loads((ROOT / "vendor/event_fifo/provenance.json").read_text())
        self.assertEqual(receipt["template_parameters"], {"MODE_9K": 0, "MODE_18K": 1})
        self.assertFalse(receipt["ddr_compatibility_claim"])
        self.assertEqual(len(receipt["inputs"]), 4)
        for entry in receipt["inputs"]:
            self.assertEqual(hashlib.sha256((ROOT / entry["path"]).read_bytes()
                                           ).hexdigest().upper(), entry["sha256"])
            if entry["rendered_template"]:
                self.assertIn(entry["path"], config["sources"])
            else:
                self.assertEqual(entry["path"], "vendor/event_fifo/GTP_DRM18K.v")
                self.assertNotIn(entry["path"], config["sources"])
                self.assertEqual(entry["sha256"], entry["source_sha256"])
                self.assertEqual(entry["sha256"],
                                 "38834E5F3C32C0EE336CB3CEF1DB124CAC143476B5AABA064AE0BD82837671F3")

    def test_single_fifo_atomic_combined_event(self):
        text = (ROOT / "rtl/capture/camera_event_cdc.v").read_text()
        self.assertEqual(text.count("ipml_fifo_v1_14_event_fifo #("), 1)
        for token in ('.c_WR_DATA_WIDTH(128)', '.c_RD_DATA_WIDTH(128)',
                      '.c_WR_DEPTH_WIDTH(9)', '.c_RD_DEPTH_WIDTH(9)',
                      '.c_OUTPUT_REG(0)', '.c_PREFETCH_EN(0)', '.c_FIFO_TYPE("ASYN")',
                      '.wr_en(write_enable)', '.rd_en(read_enable)',
                      '.wr_rst(!source_reset_n)', '.rd_rst(!sink_reset_n)',
                      '.rd_data(read_data)', '.wr_data(write_data)',
                      '.wr_full(full)', '.rd_empty(empty)'):
            self.assertIn(token, text)
        compact = re.sub(r"\s+", "", text)
        self.assertIn("wire[127:0]write_data={4'd0,frame_start,frame_done,frame_good,"
                      "pixel_valid,result_errors,result_frame_id,frame_id,"
                      "pixel_y,pixel_x,pixel_data};", compact)
        self.assertIn("pixel_valid || frame_start || frame_done", text)
        self.assertNotIn("gray", text.lower())

    def test_shared_reset_fail_stop_and_elastic_read(self):
        text = (ROOT / "rtl/capture/camera_event_cdc.v").read_text()
        self.assertEqual(text.count("reset_sync "), 2)
        self.assertEqual(text.count("cdc_bit_sync "), 4)
        self.assertEqual(text.count(".async_reset_n(reset_n)"), 2)
        for token in ("source_fault <= 1", "source_overflow <= 1",
                      "sink_fault_latched <= 1", "sink_cancel || source_fault_sink",
                      "sink_fault_latched || source_fault_sink || sink_cancel",
                      "!source_fault && !full",
                      "!empty && (!output_valid || event_ready)",
                      "else if (!output_valid || event_ready) output_valid <= !empty",
                      "assign event_data = read_data[123:0]"):
            self.assertIn(token, text)
        self.assertNotIn(".async_level(event_data", text)
        self.assertNotIn("assign event_valid = !empty", text)

    def test_real_dvp_and_fault_scoreboards(self):
        tb = (ROOT / "sim/camera_event_cdc_tb.v").read_text()
        for token in ("camera_dvp_rx #(", "camera_event_cdc dut (",
                      "event_dvp_case front", ".CASE_ID(1)", "event_raw_case raw",
                      "event_data !== queue[head]", "event_data !== queue[received]",
                      "stalled output changed", "for(f=0;f<600;f=f+1)",
                      "while(!other_finished) frame", "frame_pixels != 12",
                      "source_fault || sink_fault", "clock_running=0",
                      "overflow auto-resumed", "cancel auto-resumed",
                      "GTP_GRS GRS_INST"):
            self.assertIn(token, tb)
        for token in ("force ", "dut.storage", "dut.source", "dut.sink"):
            self.assertNotIn(token, tb)

    def test_entry_and_unchanged_board_boundary(self):
        build = (ROOT / "scripts/build.ps1").read_text()
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        self.assertIn("'EventCdc' { 'project/event_cdc.json' }", build)
        self.assertIn("'EventCdc' { 'camera_event_cdc_tb' }", setup)
        for marker in ("event_early_source", "event_raw_payload",
                       "event_dvp_wrap_backpressure", "event_dvp_abort",
                       "event_dvp_overflow", "event_dvp_stopped_cancel",
                       "event_dvp_reset_recovery", "event_dvp_isolation",
                       "camera_event_cdc_tb"):
            self.assertIn("PASS " + marker, setup)
        tcl = (ROOT / "project/modelsim.tcl").read_text()
        self.assertRegex(tcl, r'simulation_suite in \{[^}]*\bEventCdc\b[^}]*\} && !\$full_library')
        self.assertIn("file join $root vendor event_fifo GTP_DRM18K.v", tcl)
        self.assertNotIn("camera_event_cdc",
                         (ROOT / "rtl/board/dual_camera_top.v").read_text())


if __name__ == "__main__":
    unittest.main(verbosity=2)
