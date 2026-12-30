"""S1 packaging checks, not HDL simulation or electrical/timing signoff."""
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]


def load_json(relative):
    return json.loads((ROOT / relative).read_text(encoding="utf-8-sig"))


class BaselineTests(unittest.TestCase):
    def test_project_inputs_are_local(self):
        config = load_json("project/project.json")
        self.assertEqual(config["top"], "dual_camera_top")
        self.assertEqual(config["part"], {
            "family": "Logos", "device": "PGL50H",
            "speedgrade": "-6", "package": "FBG484",
        })
        inputs = config["sources"] + config["constraints"]
        self.assertEqual(len(inputs), len(set(inputs)))
        for relative in inputs:
            path = (ROOT / relative).resolve()
            self.assertTrue(path.is_relative_to(ROOT))
            self.assertTrue(path.is_file(), relative)

    def test_vendor_source_closure(self):
        vendor = ROOT / "vendor/DDR3_50H"
        tree = ET.parse(vendor / "DDR3_50H.idf")
        sources = tree.findall("./file_list/source/file")
        self.assertGreater(len(sources), 0)
        for element in sources:
            path = (vendor / element.attrib["pathname"]).resolve()
            self.assertTrue(path.is_relative_to(vendor))
            self.assertTrue(path.is_file(), str(path))

    def test_import_hashes(self):
        receipt = load_json("docs/reference_import.json")
        self.assertEqual(len(receipt["ip_files"]), 67)
        for entry in receipt["ip_files"]:
            actual = hashlib.sha256((ROOT / entry["path"]).read_bytes()).hexdigest()
            self.assertEqual(actual.upper(), entry["sha256"])
        pins = (ROOT / "constraints/mes50hp_pins.fdc").read_bytes()
        self.assertEqual(hashlib.sha256(pins).hexdigest().upper(),
                         receipt["pin_subset_sha256"])

    def test_pin_coverage_and_unique_locations(self):
        # Deliberately limited to the simple numeric ANSI ports in our S1 top.
        top = (ROOT / "rtl/board/dual_camera_top.v").read_text()
        header = top.split(");", 1)[0]
        ports = {}
        for direction, high, low, name in re.findall(
                r"\b(input|output|inout)\s+wire\s+"
                r"(?:\[(\d+):(\d+)\]\s+)?(\w+)", header):
            names = ([f"{name}[{index}]" for index in range(int(low), int(high)+1)]
                     if high else [name])
            ports.update((pin, direction.upper()) for pin in names)
        self.assertEqual(len(ports), 79)
        attributes = {}
        for line in (ROOT / "constraints/mes50hp_pins.fdc").read_text().splitlines():
            if not line or line.startswith("#"):
                continue
            match = re.fullmatch(
                r"define_attribute \{p:([^}]+)\} \{([^}]+)\} \{([^}]+)\}", line)
            self.assertIsNotNone(match, line)
            pin, key, value = match.groups()
            self.assertNotIn((pin, key), attributes)
            attributes[pin, key] = value
        locations = {pin: value for (pin, key), value in attributes.items()
                     if key == "PAP_IO_LOC"}
        self.assertEqual(set(ports), set(locations))
        self.assertEqual(len(locations), len(set(locations.values())))
        for pin, direction in ports.items():
            self.assertEqual(attributes[pin, "PAP_IO_DIRECTION"], direction)
        self.assertEqual(locations["sys_clk"], "P20")
        self.assertEqual(locations["cmos1_reset"], "W10")
        self.assertEqual(locations["cmos2_reset"], "AB4")

    def test_no_reference_dependency_in_entry_points(self):
        paths = [ROOT / "project/project.json", ROOT / "project/build.tcl",
                 ROOT / "scripts/build.ps1", ROOT / "scripts/run_sim.ps1"]
        paths += list((ROOT / "rtl").rglob("*.v"))
        for path in paths:
            content = path.read_text()
            self.assertNotIn("FPGA_V3.1", content, str(path))
            self.assertNotIn("BaiduNetdiskDownload", content, str(path))

    def test_powershell_syntax(self):
        shell = shutil.which("pwsh") or shutil.which("powershell")
        self.assertIsNotNone(shell, "PowerShell required for script parsing")
        for script in (ROOT / "scripts").glob("*.ps1"):
            quoted = str(script).replace("'", "''")
            command = (
                "$tokens=$null; $errors=$null; "
                f"[void][System.Management.Automation.Language.Parser]::ParseFile('{quoted}',"
                "[ref]$tokens,[ref]$errors); "
                "if($errors.Count){$errors | Out-String | Write-Output; exit 1}"
            )
            result = subprocess.run([shell, "-NoProfile", "-Command", command],
                                    capture_output=True, text=True,
                                    encoding="utf-8", errors="replace")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_pds_synchronizer_attributes(self):
        for relative in ("rtl/cdc/cdc_bit_sync.v", "rtl/clock_reset/reset_sync.v"):
            text = (ROOT / relative).read_text()
            self.assertIn("/* synthesis PAP_ASYNC_REG = 1 */", text)
            self.assertNotIn("(* ASYNC_REG", text)

    def test_import_refuses_existing_targets(self):
        shell = shutil.which("pwsh") or shutil.which("powershell")
        self.assertIsNotNone(shell)
        result = subprocess.run([
            shell, "-NoProfile", "-File", str(ROOT / "scripts/import_reference.ps1"),
            "-ReferenceRoot", str(ROOT),
        ], capture_output=True, text=True, encoding="utf-8", errors="replace")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Refusing existing target", result.stdout + result.stderr)
        self.test_import_hashes()

    def test_build_refuses_existing_run(self):
        shell = shutil.which("pwsh") or shutil.which("powershell")
        self.assertIsNotNone(shell)
        runs = ROOT / "build_runs"
        runs.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="test_existing_", dir=runs) as folder:
            result = subprocess.run([
                shell, "-NoProfile", "-File", str(ROOT / "scripts/build.ps1"),
                "-RunName", Path(folder).name,
            ], capture_output=True, text=True, encoding="utf-8", errors="replace")
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Refusing existing run", result.stdout + result.stderr)
            self.assertEqual(list(Path(folder).iterdir()), [])


if __name__ == "__main__":
    unittest.main(verbosity=2)
