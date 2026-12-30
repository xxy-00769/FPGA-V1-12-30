"""Check the budget and pause placement examples without PDS or ModelSim."""
from fractions import Fraction
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from audit_dual_camera_service import budget, fraction_record, snapshot


class DualCameraServiceAuditTests(unittest.TestCase):
    def test_720p30_capture_and_1080p60_full_width_source_reads(self):
        average = budget(84_000_000, 0, 2500)["average"]
        self.assertEqual(average["bytes_per_frame"], 1_843_200)
        self.assertEqual(average["beats_per_frame"], 57_600)
        self.assertEqual(average["bursts_per_frame"], 3_600)
        self.assertEqual(average["write_bursts_per_s"], 216_000)
        self.assertEqual(average["read_bursts_per_s"], 324_000)
        self.assertEqual(average["total_bytes_per_s"], 276_480_000)
        self.assertEqual(average["min_data_cycle_fraction_of_user_clock"], Fraction(108, 625))

    def test_horizontal_blanking_is_too_short_even_for_ideal_pair_of_rows(self):
        display = budget(84_000_000, 0, 2500)["display"]
        self.assertEqual(display["horizontal_blank_user_cycles"], Fraction(56_000, 297))
        self.assertEqual(display["vertical_blank_s"], Fraction(1, 1500))
        self.assertEqual(display["min_data_cycles_for_two_source_rows"], 320)
        self.assertGreater(display["min_data_cycles_for_two_source_rows"],
                           display["horizontal_blank_user_cycles"])

    def test_same_25us_pause_has_different_effect_by_placement(self):
        result = budget(84_000_000, 0, 2500)
        self.assertEqual(result["assumptions"]["stall_s"], Fraction(1, 40_000))
        fifo = result["fifo"]
        self.assertEqual(fifo["pause_at_synthetic_href_start"]["pixel_events_arriving_during_pause"], 1050)
        self.assertFalse(fifo["pause_in_synthetic_idle_window"]["exceeds_nominal_fifo_depth"])
        self.assertTrue(fifo["pause_at_synthetic_href_start"]["exceeds_depth_even_with_one_free_prefetch_entry"])
        display = result["display"]
        self.assertEqual(display["front"]["release_to_line_head_pixels"], 3120)
        self.assertEqual(display["rear"]["release_to_line_head_pixels"], 3760)
        for camera in ("front", "rear"):
            row = display[camera]
            self.assertLess(row["available_user_cycles_pause_at_slot_release"], 160)
            self.assertGreater(row["available_user_cycles_pause_outside_window"], 160)
            self.assertTrue(row["deadline_impossible_even_without_other_overhead"])

    def test_row_windows_and_peak_events_are_distinct_from_average_load(self):
        short = budget(84_000_000, 0, 100)
        long = budget(84_000_000, 0, 2000)
        self.assertEqual(short["average"], long["average"])
        self.assertFalse(short["display"]["front"]["deadline_impossible_even_without_other_overhead"])
        self.assertTrue(long["display"]["front"]["deadline_impossible_even_without_other_overhead"])
        self.assertFalse(long["display"]["rear"]["deadline_impossible_even_without_other_overhead"])
        full_line = budget(84_000_000, 0, 5000)["fifo"]["pause_at_synthetic_href_start"]
        self.assertEqual(full_line["pixel_events_arriving_during_pause"], 1280)

    def test_initial_backlog_and_possible_prefetch_change_fifo_boundary(self):
        def active(stall):
            return budget(200_000_000, 10, stall)["fifo"]["pause_at_synthetic_href_start"]

        self.assertFalse(active(502)["exceeds_nominal_fifo_depth"])
        self.assertTrue(active(503)["exceeds_nominal_fifo_depth"])
        self.assertFalse(active(503)["exceeds_depth_even_with_one_free_prefetch_entry"])
        self.assertTrue(active(504)["exceeds_depth_even_with_one_free_prefetch_entry"])

    def test_fraction_serialization_does_not_round(self):
        data = json.loads(json.dumps(Fraction(56_000, 297), default=fraction_record))
        self.assertEqual(data, {"numerator": 56_000, "denominator": 297})

    def test_invalid_parameters_and_existing_directory_are_rejected(self):
        for args in ((0, 0, 2500), (84_000_000, -1, 2500),
                     (84_000_000, 513, 2500), (84_000_000, 0, 0)):
            with self.subTest(args=args), self.assertRaises(ValueError):
                budget(*args)
        with TemporaryDirectory() as directory:
            project = Path(directory)
            run = project / "build_runs" / "existing"
            run.mkdir(parents=True)
            marker = run / "prior_result"
            marker.write_text("keep", encoding="utf-8")
            with self.assertRaises(FileExistsError):
                snapshot(project, run.name, {}, [])
            self.assertEqual(marker.read_text(encoding="utf-8"), "keep")
            with self.assertRaises(ValueError):
                snapshot(project, "../escape", {}, [])
