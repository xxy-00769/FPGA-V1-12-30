"""Check diagnostic packaging boundaries, not PHY or device behavior."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class DdrDiagnosticTests(unittest.TestCase):
    def test_only_diagnostic_target_connects_ddr_user_bus(self):
        baseline = json.loads((ROOT / "project/project.json").read_text())
        diagnostic = json.loads((ROOT / "project/ddr_diagnostic.json").read_text())
        self.assertEqual(baseline["top"], "dual_camera_top")
        self.assertEqual(diagnostic["top"], "ddr_diagnostic_top")
        for key in ("part", "constraints"):
            self.assertEqual(diagnostic[key], baseline[key])
        ip = "vendor/DDR3_50H/DDR3_50H.idf"
        for config in (baseline, diagnostic):
            self.assertIn(ip, config["sources"])
        self.assertNotIn("rtl/memory/ddr_diagnostic.v", baseline["sources"])
        top = (ROOT / "rtl/board/ddr_diagnostic_top.v").read_text()
        for pin in ("cmos1_reset", "cmos2_reset", "rstn_out"):
            self.assertIn(f"assign {pin} = 1'b0;", top)
        self.assertIn("DDR3_50H u_DDR3_50H", top)
        self.assertNotIn(".*", top)

    def test_simulation_uses_native_port_stimulus_not_a_phy_model(self):
        script = (ROOT / "sim/modelsim_compile.do").read_text()
        block = script.split('elseif {$simulation_suite eq "DdrDiagnostic"}', 1)[1]
        block = block.split("} else", 1)[0]
        for source in ("ddr_diagnostic.v", "ddr_native_burst.v",
                       "ddr_readback_probe.v", "ddr_diagnostic_tb.v"):
            self.assertIn(source, block)
        for dependency in ("vendor", "ddr_diagnostic_top", "DDR3_50H"):
            self.assertNotIn(dependency, block)

    def test_timing_entry_does_not_sign_off_or_generate_bitstream(self):
        run = (ROOT / "scripts/check_ddr_diagnostic_timing.ps1").read_text()
        tcl = (ROOT / "scripts/ddr_diagnostic_timing.tcl").read_text()
        self.assertIn("Refusing existing implementation", run)
        self.assertIn("timing_signoff = 'NOT_EVALUATED'", run)
        self.assertIn("bitstream_generated = $false", run)
        self.assertIn('$project_top ne "ddr_diagnostic_top"', tcl)
        self.assertIn("\npnr\n", tcl)
        self.assertIn("\nreport_timing\n", tcl)
        self.assertTrue(tcl.rstrip().endswith("exit"))
        for command in ("gen_bit_stream", "program_device", "set_false_path",
                        "set_clock_groups"):
            self.assertNotIn(command, run + tcl)

    def test_sstl_trial_is_opt_in_and_has_no_board_side_effects(self):
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertIn("$DdrSstlTrial -and ($Target -ne 'DdrDiagnostic' -or $Stage -ne 'Map')", build)
        self.assertIn("constraints/ddr_sstl_trial_pins.fdc", build)
        self.assertIn("derived_inputs=$derivedInputs", build)
        placement = (ROOT / "scripts/check_ddr_diagnostic_timing.ps1").read_text()
        self.assertIn("@($manifest.derived_inputs)", placement)
        for project in ("project", "ddr_diagnostic"):
            config = json.loads((ROOT / f"project/{project}.json").read_text())
            self.assertIn("constraints/mes50hp_pins.fdc", config["constraints"])
            self.assertNotIn("constraints/ddr_sstl_trial_pins.fdc", config["constraints"])

    def test_gate_priority_trial_only_routes_one_net_to_two_pll_loads(self):
        route = "constraints/diagnostics/ddr_ioclk_gate.rcf"
        for project in ("project", "ddr_diagnostic"):
            config = json.loads((ROOT / f"project/{project}.json").read_text())
            self.assertNotIn(route, config["constraints"])
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertIn("$DdrGatePriorityTrial -and !$DdrSstlTrial", build)
        self.assertIn(f"$config.constraints += '{route}'", build)
        commands = (ROOT / route).read_text().splitlines()
        self.assertEqual(len(commands), 1)
        self.assertTrue(commands[0].startswith("def_route -prior_net {u_DDR3_50H/ddrphy_ioclk_gate} -load "))
        self.assertEqual(commands[0].count("/goppll:CLKOUT0_SYN;"), 2)

    def test_ddr_termination_trial_is_separate_and_scoped_to_data_pads(self):
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertIn("$DdrTerminationTrial -and (!$DdrSstlTrial -or $DdrGatePriorityTrial)", build)
        self.assertIn("mem_(?:dq|dqs|dqs_n)", build)
        self.assertIn("Compare-Object $expected $actual", build)
        self.assertIn("define_attribute {p:${1}} {PAP_IO_DDR_TERM_MODE} {ON}", build)
        original = (ROOT / "constraints/mes50hp_pins.fdc").read_text()
        self.assertNotIn("PAP_IO_DDR_TERM_MODE", original)

    def test_phy_cascade_trial_preserves_nonclock_constraints_and_gates(self):
        name = "constraints/diagnostics/ddr_phy_cascade.fdc"
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertIn("$DdrPhyCascadeTrial -and !$DdrTerminationTrial", build)
        for project in ("project", "ddr_diagnostic"):
            config = json.loads((ROOT / f"project/{project}.json").read_text())
            self.assertNotIn(name, config["constraints"])
        baseline = (ROOT / "constraints/mes50hp_clocks.fdc").read_text()
        trial = (ROOT / name).read_text()
        unchanged = ("create_clock", "create_generated_clock -name ioclk_gate_clk",
                     "set_clock_uncertainty", "define_attribute")
        self.assertEqual(
            [line for line in trial.splitlines() if line.startswith(unchanged)],
            [line for line in baseline.splitlines() if line.startswith(unchanged)],
        )
        self.assertNotRegex(trial, r"(?m)^\s*set_(false_path|clock_groups|multicycle_path|input_delay|output_delay)\b")
        self.assertIn("[get_clocks {phy_pll0_clkout0}] -divide_by 4", trial)
        self.assertEqual(trial.count("[get_clocks {phy_pll0_clkout0}] -divide_by 1"), 2)
        self.assertEqual(trial.count("[get_clocks {phy_pll1_clkout0}] -divide_by 1"), 1)

    def test_controller_reset_trial_is_scoped_to_a_derived_ip_wrapper(self):
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertIn("$DdrControllerResetTrial -and ($Target -ne 'DdrDiagnostic' -or $Stage -ne 'Map')", build)
        self.assertIn("$DdrControllerResetTrial -and $DdrSstlTrial -and !$DdrPhyCascadeTrial", build)
        self.assertIn("$trialIp = 'derived_vendor/DDR3_50H'", build)
        self.assertIn(".clk(ddrphy_clkin), .async_reset_n(ddr_rstn)", build)
        self.assertIn("Reset trial changed an IP dependency", build)
        base = (ROOT / "vendor/DDR3_50H/DDR3_50H.v").read_text()
        self.assertNotIn("ddrc_local_rstn", base)
