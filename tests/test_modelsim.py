"""Integration packaging checks; these do not run the HDL simulator."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


class ModelsimTests(unittest.TestCase):
    def test_no_old_project_dependency(self):
        paths = [ROOT / "scripts/setup_modelsim.ps1", ROOT / "project/modelsim.tcl"]
        paths += list((ROOT / "sim").glob("modelsim*.do"))
        for path in paths:
            text = path.read_text()
            self.assertNotIn("FPGA_V3.1", text)
            self.assertNotIn("BaiduNetdiskDownload", text)

    def test_module_scope_is_explicit(self):
        script = (ROOT / "sim/modelsim_compile.do").read_text()
        for path in ("clock_reset power_on_reset.v", "clock_reset reset_sync.v",
                     "cdc cdc_bit_sync.v", "testbench reset_cdc_tb.v",
                     "testbench pds_link_tb.v"):
            self.assertIn(path, script)
        self.assertNotIn("dual_camera_top.v", script)
        self.assertNotIn(".vp", script)
        bench = (ROOT / "sim/pds_link_tb.v").read_text()
        self.assertIn("GTP_GRS GRS_INST", bench)
        self.assertIn("PASS pds_primitive_smoke", bench)
        run = (ROOT / "sim/modelsim_run.do").read_text()
        self.assertIn("work.$simulation_top", run)
        self.assertIn("camera_dvp_rx.v", script)
        self.assertIn("camera_capture_tb.v", script)
        self.assertIn("onerror {quit -code 1}", run)
        self.assertIn("onfinish exit", run)

    def test_setup_refuses_existing_run(self):
        shell = shutil.which("pwsh") or shutil.which("powershell")
        self.assertIsNotNone(shell)
        runs = ROOT / "build_runs"
        runs.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="test_modelsim_", dir=runs) as folder:
            result = subprocess.run([
                shell, "-NoProfile", "-File", str(ROOT / "scripts/setup_modelsim.ps1"),
                "-RunName", Path(folder).name,
            ], capture_output=True, text=True, encoding="utf-8", errors="replace")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Refusing existing run", result.stdout + result.stderr)
            self.assertEqual(list(Path(folder).iterdir()), [])

    def test_all_completion_summaries_must_be_clean(self):
        shell = shutil.which("pwsh") or shutil.which("powershell")
        self.assertIsNotNone(shell)
        script = str(ROOT / "scripts/setup_modelsim.ps1").replace("'", "''")
        command = (
            "$tokens=$null; $errors=$null; "
            "$ast=[System.Management.Automation.Language.Parser]::ParseFile("
            f"'{script}',[ref]$tokens,[ref]$errors); "
            "$fn=$ast.Find({param($node) "
            "$node -is [System.Management.Automation.Language.FunctionDefinitionAst] "
            "-and $node.Name -eq 'Assert-CleanModelsimSummary'},$true); "
            "if(!$fn){throw 'Log validator missing'}; "
            "Invoke-Expression $fn.Extent.Text; "
            "$cases=@("
            "@{text=\"Errors: 0, Warnings: 0`n# Errors: 0, Warnings: 0\";pass=$true},"
            "@{text=\"Errors: 0, Warnings: 0`nErrors: 0, Warnings: 22\";pass=$false},"
            "@{text=\"Errors: 1, Warnings: 0`nErrors: 0, Warnings: 0\";pass=$false},"
            "@{text='PASS only';pass=$false}"
            "); "
            "foreach($case in $cases){"
            "$passed=$true; "
            "try{Assert-CleanModelsimSummary -Text $case.text}catch{$passed=$false}; "
            "if($passed -ne $case.pass){throw 'Log validator accepted/rejected wrong case'}"
            "}"
        )
        result = subprocess.run(
            [shell, "-NoProfile", "-Command", command],
            capture_output=True, text=True, encoding="utf-8", errors="replace")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
