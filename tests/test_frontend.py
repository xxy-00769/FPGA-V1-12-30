"""Frontend packaging/wiring guards, not physical CDC or board signoff."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import unittest


ROOT = Path(__file__).resolve().parents[1]


class FrontendTests(unittest.TestCase):
    def test_real_synthesizable_top_and_local_sources(self):
        config = json.loads((ROOT / "project/frontend.json").read_text())
        linkage = json.loads((ROOT / "project/camera_link.json").read_text())
        baseline = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(config["top"], "camera_frontend")
        self.assertEqual(config["part"], baseline["part"])
        self.assertEqual(config["constraints"], [])
        for path in (ROOT / "project").glob("*.json"):
            self.assertFalse(json.loads(path.read_text()).get("disable_io_insertion", False))
        self.assertEqual(config["sources"], linkage["sources"] + [
            "rtl/capture/camera_frontend.v",
        ])
        for path in config["sources"]:
            self.assertTrue((ROOT / path).resolve().is_relative_to(ROOT))
            self.assertTrue((ROOT / path).is_file())
        self.assertNotIn("rtl/capture/camera_frontend.v", baseline["sources"])
        self.assertNotIn("camera_frontend", (ROOT / "rtl/board/dual_camera_top.v").read_text())

    def test_direct_connections_and_domain_boundary(self):
        text = (ROOT / "rtl/capture/camera_frontend.v").read_text()
        # Check complete named-port maps, including explicitly disabled lab ports.
        # This intentionally covers this wrapper's simple static syntax only.
        for instance in ("startup", "initializer", "control", "receiver", "watchdog"):
            match = re.search(r"\)\s+" + instance + r"\s*\((.*?)\n    \);", text, re.S)
            if match is None:
                match = re.search(r"\b" + instance + r"\s*\((.*?)\n    \);", text, re.S)
            self.assertIsNotNone(match, instance)
            pairs = re.findall(r"\.(\w+)\(([^()]*)\)", match[1])
            actual = dict(pairs)
            self.assertEqual(len(pairs), len(actual))
            module = {
                "startup": "camera_startup_ctrl", "initializer": "camera_ov5640_init",
                "control": "camera_capture_ctrl", "receiver": "camera_dvp_rx",
                "watchdog": "camera_stream_watchdog",
            }[instance]
            header = (ROOT / f"rtl/capture/{module}.v").read_text().split(");", 1)[0]
            ports = re.findall(r"\b(?:input|output|inout)\s+(?:wire|reg)\s+"
                               r"(?:\[[^]]+\]\s+)?(\w+)", header)
            expected = {port: port for port in ports}
            expected.update({
                "startup": {"clk": "ctrl_clk", "phase": "startup_phase"},
                "initializer": {"clk": "ctrl_clk", "start": "init_start",
                                "busy": "init_busy", "phase": "init_phase",
                                "error_code": "init_error",
                                "runtime_request": "1'b0", "runtime_bars": "1'b0",
                                "runtime_ready": "", "runtime_done": ""},
                "control": {"configured": "capture_allowed"},
                "receiver": {"reset_n": "pclk_reset_n"},
                "watchdog": {"monitor_enable": "monitor_active"},
            }[instance])
            self.assertEqual(actual, expected, instance)
        self.assertIn("configured && startup_ready &&\n"
                      "        power_ready && xclk_ready && !failed", text)
        self.assertIn("monitor_request && capture_request && capture_allowed", text)
        for token in ("always @", "cdc_bit_sync ", "reset_sync ", "assign capture_enable"):
            self.assertNotIn(token, text)
        for token in (".CLOCK_HZ(CLOCK_HZ)", ".SCCB_HZ(SCCB_HZ)",
                      ".WAIT_TICKS(WAIT_TICKS)", ".ROTATE_180(ROTATE_180)",
                      ".FRAME_WIDTH(FRAME_WIDTH)", ".FRAME_HEIGHT(FRAME_HEIGHT)",
                      ".VSYNC_ACTIVE_HIGH(VSYNC_ACTIVE_HIGH)"):
            self.assertIn(token, text)

    def test_dual_production_instances_use_shared_fault_scoreboard(self):
        tb = (ROOT / "sim/camera_frontend_tb.v").read_text()
        self.assertEqual(tb.count(".USE_FRONTEND(1)"), 2)
        self.assertIn(".CASE_ID(1)", tb)
        shared = (ROOT / "sim/camera_link_tb.v").read_text()
        for token in ("parameter USE_FRONTEND=0",
                      "if (USE_FRONTEND) begin : production", "camera_frontend #(",
                      ".USE_FRONTEND(USE_FRONTEND)", ".ROTATE_180(ROTATE_180)",
                      ".VSYNC_ACTIVE_HIGH(VSYNC_ACTIVE_HIGH)",
                      "front.pclk_budget=0", "front.frame_budget=0",
                      "frontend successful diagnostic passthrough mismatch",
                      "frontend failure diagnostic passthrough mismatch",
                      "XCLK declaration did not directly revoke",
                      "power declaration did not directly revoke",
                      "frontend automatically retried"):
            self.assertIn(token, shared)
        for token in ("force ", "dut.initializer", "dut.control", "dut.watchdog"):
            self.assertNotIn(token, shared)

    def test_formal_target_separate_from_link_compile_only(self):
        for name in ("scripts/build.ps1", "scripts/setup_modelsim.ps1"):
            text = (ROOT / name).read_text()
            self.assertRegex(text, r"\[ValidateSet\([^\r\n)]*'Frontend'[^\r\n)]*\)\]\[string\]\$(Target|Suite)\b")
            self.assertIn("= 'Baseline'", text)
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertIn("'Frontend' { 'project/frontend.json' }", build)
        self.assertIn("$Target -eq 'CameraLink' -and $Stage -ne 'Compile'", build)
        self.assertIn("$Target -eq 'Frontend' -and $Stage -eq 'Map'", build)
        tcl = (ROOT / "project/build.tcl").read_text()
        self.assertNotIn("-disable_io_insertion", tcl)
        self.assertIn("\nsynthesize -ads\n", tcl)
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        self.assertIn("'Frontend' { 'camera_frontend_tb' }", setup)
        for marker in ("budgets", "power_loss", "tb"):
            self.assertIn("PASS camera_frontend_" + marker, setup)
        for script in ("modelsim_compile.do", "modelsim_run.do"):
            self.assertIn('simulation_suite eq "Frontend"', (ROOT / "sim" / script).read_text())
        shell = shutil.which("pwsh") or shutil.which("powershell")
        self.assertIsNotNone(shell)
        result = subprocess.run([
            shell, "-NoProfile", "-File", str(ROOT / "scripts/build.ps1"),
            "-Target", "Frontend", "-Stage", "Map",
        ], capture_output=True, text=True, encoding="utf-8", errors="replace")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Direct Map is blocked", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
