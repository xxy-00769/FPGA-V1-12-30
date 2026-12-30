"""Offline-probe packaging checks, not a clock route or STA report."""
from pathlib import Path
import json
import re
import unittest
from fractions import Fraction


ROOT = Path(__file__).resolve().parents[1]
PROJECT = "project/hdmi_pixel_probe.json"


class HdmiPixelProbeTests(unittest.TestCase):
    def test_project_does_not_enable_any_video_io(self):
        probe = json.loads((ROOT / PROJECT).read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(probe["part"], baseline["part"])
        self.assertNotEqual(probe["top"], baseline["top"])
        self.assertNotIn("rtl/diagnostics/hdmi_pixel_probe.v", baseline["sources"])
        self.assertTrue(all(src.startswith("rtl/") and "/board/" not in src
                            for src in probe["sources"]))
        fdc = (ROOT / probe["constraints"][0]).read_text()
        self.assertEqual(dict(re.findall(r"\{p:(\w+)\} \{PAP_IO_LOC\} \{(\w+)\}", fdc)),
                         {"sys_clk": "P20", "probe_led": "B2"})
        self.assertNotRegex(fdc, r"(?m)^\s*set_(false_path|clock_groups|input_delay|output_delay)\b")
        self.assertNotRegex(fdc, r"PAP_CLOCK_DEDICATED_ROUTE\} \{FALSE\}")

    def test_sta_clock_tracks_rtl_dividers(self):
        design = (ROOT / "rtl/diagnostics/hdmi_pixel_probe.v").read_text()
        fdc = (ROOT / "constraints/diagnostics/hdmi_pixel_probe.fdc").read_text()
        params = {key: int(value) for key, value in re.findall(r"\.STATIC_(\w+)\((\d+)\)", design)}
        ratio = re.search(r"-multiply_by (\d+) -divide_by (\d+)", fdc)
        self.assertIsNotNone(ratio)
        multiply, divide = map(int, ratio.groups())
        self.assertEqual(multiply, params["RATIOF"] * params["RATIOM"])
        self.assertEqual(divide, params["RATIOI"] * params["RATIO0"])
        self.assertEqual(params["DUTY0"], params["RATIO0"])
        self.assertIn("[get_pins {u_pll/CLKOUT0}]", fdc)

    def test_forward_probe_only_binds_clock_and_held_reset(self):
        probe = json.loads((ROOT / "project/hdmi_clock_forward_probe.json").read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(probe["part"], baseline["part"])
        self.assertEqual(probe["top"], "hdmi_clock_forward_probe")
        rtl = "rtl/diagnostics/hdmi_clock_forward_probe.v"
        self.assertNotIn(rtl, baseline["sources"])
        self.assertNotIn(rtl, json.loads((ROOT / PROJECT).read_text())["sources"])
        self.assertEqual(probe["sources"], [
            "rtl/clock_reset/reset_sync.v", "rtl/display/video_scan_timing.v",
            "rtl/display/hdmi_test_pattern.v", rtl,
        ])
        fdc = (ROOT / probe["constraints"][0]).read_text()
        self.assertEqual(dict(re.findall(r"\{p:(\w+)\} \{PAP_IO_LOC\} \{(\w+)\}", fdc)),
                         {"sys_clk": "P20", "probe_led": "B2", "hdmi_pclk": "M22", "rstn_out": "R17"})
        self.assertNotRegex(fdc, r"(?m)^\s*set_(false_path|clock_groups|input_delay|output_delay)\b")
        self.assertNotRegex(fdc, r"PAP_CLOCK_DEDICATED_ROUTE\} \{FALSE\}")
        design = (ROOT / rtl).read_text()
        self.assertIn("assign rstn_out = 1'b0;", design)
        self.assertIn(".CLKOUT0(hdmi_pclk)", design)
        self.assertIn(".CLKIN(hdmi_pclk), .CLKOUT(pix_clk)", design)
        self.assertRegex(design, r"hdmi_test_pattern u_pattern\s*\(\s*\.pix_clk\(pix_clk\)")
        self.assertIn("{n:hdmi_pclk} {PAP_CLOCK_DEDICATED_ROUTE} {TRUE}", fdc)

    def test_forward_probe_reuses_reference_pixel_pll_ratio(self):
        source_regs = ("rtl/diagnostics/hdmi_pixel_probe.v",
                       "rtl/diagnostics/hdmi_clock_forward_probe.v")
        configs = [
            re.findall(r"\.STATIC_(\w+)\((?:USE_27_MHZ \? \d+ : )?(\d+)\)", (ROOT / p).read_text())
            for p in source_regs
        ]
        self.assertEqual(configs[0], configs[1])
        constraints = ("constraints/diagnostics/hdmi_pixel_probe.fdc",
                       "constraints/diagnostics/hdmi_clock_forward_probe.fdc")
        clocks = ["\n".join(line for line in (ROOT / p).read_text().splitlines()
                            if not line.lstrip().startswith("#")).split("create_clock", 1)[1]
                  for p in constraints]
        self.assertTrue(clocks[1].startswith(clocks[0]))
        self.assertRegex(clocks[1], r"create_generated_clock -name probe_m22 "
                                    r"-source \[get_pins \{u_pll/CLKOUT0\}\] \\\n"
                                    r"\s+-master_clock \[get_clocks \{probe_pixel\}\] "
                                    r"-divide_by 1 \[get_ports \{hdmi_pclk\}\]")

    def test_27_mhz_probe_changes_only_the_reference_and_clock_model(self):
        old = json.loads((ROOT / "project/hdmi_clock_forward_probe.json").read_text())
        trial = json.loads((ROOT / "project/hdmi_clock_forward_27_probe.json").read_text())
        self.assertEqual(trial["part"], old["part"])
        self.assertEqual(trial["sources"], old["sources"])
        self.assertNotEqual(trial["top"], old["top"])
        old_fdc = (ROOT / old["constraints"][0]).read_text()
        trial_fdc = (ROOT / trial["constraints"][0]).read_text()
        attributes = lambda text: [line for line in text.splitlines() if line.startswith("define_attribute ")]
        self.assertEqual(attributes(trial_fdc.replace("u_ref27/", "").replace("{K21}", "{P20}")),
                         attributes(old_fdc))
        self.assertIn("{PAP_IO_LOC} {K21}", trial_fdc)
        self.assertNotRegex(trial_fdc, r"(?m)^\s*set_(false_path|clock_groups|input_delay|output_delay)\b")
        self.assertIn("probe_ref -period 37.037037 [get_ports {sys_clk}]", trial_fdc)
        self.assertEqual(trial_fdc.count("[get_pins {u_ref27/u_pll/CLKOUT0}]"), 2)
        design = (ROOT / trial["sources"][-1]).read_text()
        self.assertIn("hdmi_clock_forward_probe #(.USE_27_MHZ(1'b1)) u_ref27", design)
        input_div, feedback_div = [
            int(re.search(rf"\.STATIC_{name}\(USE_27_MHZ \? (\d+) :", design)[1])
            for name in ("RATIOI", "RATIOF")
        ]
        output_div = int(re.search(r"\.STATIC_RATIO0\((\d+)\)", design)[1])
        mult, div = map(int, re.search(r"-multiply_by (\d+) -divide_by (\d+)", trial_fdc).groups())
        self.assertEqual(Fraction(mult, div), Fraction(feedback_div, input_div * output_div))
        self.assertEqual(27 * Fraction(mult, div), Fraction(297, 2))
