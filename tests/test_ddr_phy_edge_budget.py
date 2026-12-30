"""Unit checks for the isolated DDR reset path sensitivity calculations."""
from decimal import Decimal
from fractions import Fraction
from pathlib import Path
import sys
import unittest


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from audit_ddr_phy_edge_budget import classify, edge_gap, project_frequency


class DdrPhyEdgeBudgetTest(unittest.TestCase):
    def test_noninteger_ref_to_io_clock_ratio_changes_falling_edge_gap(self):
        ref = Fraction(20)
        self.assertEqual(edge_gap(ref, Fraction(5, 2), Fraction(5, 4)), Fraction(5, 4))
        self.assertEqual(edge_gap(ref, Fraction(3), Fraction(3, 2)), Fraction(1, 2))
        self.assertEqual(edge_gap(ref, Fraction(10, 3), Fraction(5, 3)), Fraction(5, 3))

    def test_coincident_positive_edges_use_strict_next_edge_for_recovery(self):
        self.assertEqual(edge_gap(Fraction(12), Fraction(3)), 3)

    def test_sweep_uses_different_capture_edges_for_the_three_paths(self):
        def path(source, destination, edges, capture, slack):
            return {"worst": {"from_clock": source, "to_clock": destination, "clock_edges": edges,
                              "launch_edge_ns": Decimal("0"), "capture_edge_ns": Decimal(capture),
                              "slack_ns": Decimal(slack)}}

        slow = {
            "recovery/ddc_training": path("ddrphy_clkin", "ioclk2", "rise-rise", "2.5", "-3.078"),
            "recovery/ddc_dqs": path("sys_clk", "ioclk0", "rise-fall", "1.25", "-1.753"),
            "removal/ddc_dqs": path("sys_clk", "ddrphy_clkin", "rise-rise", "0", "-2.733"),
        }
        estimate = project_frequency(Fraction(1000, 3), {"slow": slow})["projected_path_slack_ns"]
        self.assertEqual(estimate["slow"], {"training_recovery": -2.578,
                                           "ordinary_dqs_recovery": -2.503,
                                           "ordinary_dqs_removal": -2.733})
        slow["recovery/ddc_dqs"]["worst"]["clock_edges"] = "rise-rise"
        with self.assertRaisesRegex(ValueError, "Baseline edge relation"):
            project_frequency(Fraction(300), {"slow": slow})

    def test_dqs_dm_and_dll_remain_distinct_even_if_all_are_async_reset(self):
        source = "dut/control/ddrphy_dqs_rst/reg/CLK"
        self.assertEqual(classify(source, "dut/lane.u_ddc_dqs/opit_0/RST"), "ddc_dqs")
        self.assertEqual(classify(source, "dut/lane/u_outbuft_dm/opit_1_IOL/RESET"), "dm_lrs")
        self.assertIsNone(classify(source, "dut/ctrl/u_dll_rst_sync/ff/RS"))
        self.assertEqual(classify("dut/ddrphy_dll_rst_rg/reg/CLK", "dut/ctrl/u_dll_rst_sync/ff/RS"),
                         "dll_rs")


if __name__ == "__main__":
    unittest.main()
