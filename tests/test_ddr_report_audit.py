"""Synthetic report fixtures; this suite does not run PDS."""
import hashlib
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
import xml.etree.ElementTree as ET


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from audit_ddr_diagnostic_reports import audit, CHECKS, COVERAGE, DIAGNOSTIC_SYNC


class DdrReportAuditTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.run = Path(directory.name)
        self.reports = self.run / "prj_tasks/pnr_1/report_timing"
        (self.reports / "report_db").mkdir(parents=True)
        manifest = self.run / "input_manifest.json"
        manifest.write_text(json.dumps({
            "tool_version": "2025.2", "target": "DdrDiagnostic", "stage": "Map",
            "project": {"top": "ddr_diagnostic_top"},
        }))
        (self.run / "result.json").write_text(json.dumps({
            "target": "DdrDiagnostic", "stage": "Map", "passed": True,
        }))
        (self.run / "implementation_result.json").write_text(json.dumps({
            "map_manifest_sha256": hashlib.sha256(manifest.read_bytes()).hexdigest().upper(),
            "placement_routing_completed": True, "report_completed": True,
            "bitstream_generated": False, "programmed_hardware": False,
        }))
        (self.reports / "ddr_diagnostic_top.rtr").write_text("Design Summary : All Constraints Met.\n")
        for corner in ("slow", "fast"):
            for check in CHECKS:
                self.timing(corner, check)
        self.coverage()

    def table(self, name, headings, rows):
        root = ET.Element("tables")
        table = ET.SubElement(root, "table", id=name)
        for tag, entries in [("column_headers", headings), *(("row", row) for row in rows)]:
            element = ET.SubElement(table, tag)
            for entry in entries:
                ET.SubElement(element, "data").text = str(entry)
        ET.ElementTree(root).write(self.reports / "report_db" / f"{name}.db")

    def timing(self, corner, check, slack="0.100", failed=0):
        if check == "mpw":
            headings = ("Clock", "WPWS", "TPWS", "Failing End Point", "Total End Point")
            row = ("ioclk2", slack, "0.000", failed, 3)
        else:
            margin = ("WHS(ns)", "THS(ns)") if check in ("hold", "removal") else ("WNS(ns)", "TNS(ns)")
            headings = ("Launch Clock", "Capture Clock", *margin, "Failing Endpoints", "Total Endpoints")
            row = ("sys_clk", "ioclk2", slack, "0.000", failed, 3)
        self.table(f"report_timing_{corner}_{check}", headings, [row])

    def coverage(self, **nonzero):
        self.table("check_timing_summary", ("Check", "Number of Issues"),
                   [(key, nonzero.get(key, 0)) for key in sorted(COVERAGE)])

    def cdc_reports(self, omit=None, wrong_clock=None):
        for corner in ("slow", "fast"):
            name = f"report_clock_network_{corner}"
            root = ET.Element("tables")
            table = ET.SubElement(root, "table", id=name)
            sys_clock = ET.SubElement(table, "row")
            ET.SubElement(sys_clock, "data").text = "sys_clk (50.00MHZ) (drive 100 loads)"
            user_clock = ET.SubElement(sys_clock, "row")
            ET.SubElement(user_clock, "data").text = "ddrphy_clkin (100.00MHZ) (drive 100 loads)"
            for clock, pipes in DIAGNOSTIC_SYNC.items():
                for pipe, modules in pipes.items():
                    for module in modules:
                        for stage in range(2 if pipe == "sync_pipe" else 3):
                            key = f"diagnostic/{module}/{pipe}[{stage}]"
                            if corner == "fast" and key == omit:
                                continue
                            on_sys = clock == "sys_clk" or (corner == "fast" and key == wrong_clock)
                            leaf = ET.SubElement(sys_clock if on_sys else user_clock, "row")
                            ET.SubElement(leaf, "data").text = f"{key}/opit_0/CLK (1, 2, 3, 4)"
            ET.ElementTree(root).write(self.reports / "report_db" / f"{name}.db")

        name = "synthesize_report_cdc_summary"
        self.table(name, ("Severity", "CDC ID", "Description", "Exception", "Startpoint", "Endpoint", "Category"),
                   [("Critical", "CDC-1", "Single-bit unknown CDC circuitry", "None",
                     "mem_dq[0]", "u_DDR3_50H/wrlvl_r/D", "Unknown")])
        synth = self.run / "prj_tasks/syn_1/synthesize/report_db"
        synth.mkdir(parents=True)
        (self.reports / "report_db" / f"{name}.db").rename(synth / f"{name}.db")

    def test_clean_reports_do_not_grant_signoff(self):
        result = audit(self.run)
        self.assertEqual(result["report_status"], "NO_REPORTED_FAILURE")
        self.assertEqual(result["timing_signoff"], "NOT_GRANTED")
        self.assertEqual(set(result["corners"]), {"slow", "fast"})

    def test_report_completion_cannot_hide_violation_or_missing_coverage(self):
        self.timing("slow", "recovery", slack="-3.199", failed=2)
        self.timing("fast", "removal", failed=1)
        self.timing("fast", "mpw", slack="-0.010")
        self.coverage(no_input_delay=32, no_output_delay=78)
        result = audit(self.run)
        self.assertEqual(result["report_status"], "FAIL")
        self.assertEqual(set(result["blockers"]), {
            "slow_recovery", "fast_removal", "fast_mpw", "coverage_no_input_delay", "coverage_no_output_delay",
        })
        self.assertEqual(result["corners"]["slow"]["recovery"]["failing_groups"][0]["clocks"],
                         ["sys_clk", "ioclk2"])

    def test_passing_groups_retain_their_endpoint_counts(self):
        self.table("report_timing_slow_recovery",
                   ("Launch Clock", "Capture Clock", "WNS(ns)", "TNS(ns)",
                    "Failing Endpoints", "Total Endpoints"),
                   [("sys_clk", "ioclk2", "-0.500", "-0.500", 1, 3),
                    ("sys_clk", "ddrphy_clkin", "0.300", "0.000", 0, 16)])
        check = audit(self.run)["corners"]["slow"]["recovery"]
        self.assertEqual(check["checked_groups"], 2)
        passing = check["groups"][1]
        self.assertEqual((passing["clocks"], passing["total_endpoints"], passing["violated"]),
                         (["sys_clk", "ddrphy_clkin"], 16, False))
        self.assertEqual(len(check["failing_groups"]), 1)

    def test_duplicate_clock_groups_are_rejected(self):
        self.table("report_timing_fast_mpw",
                   ("Clock", "WPWS", "TPWS", "Failing End Point", "Total End Point"),
                   [("ioclk2", "0.400", "0.000", 0, 3),
                    ("ioclk2", "0.500", "0.000", 0, 2)])
        with self.assertRaisesRegex(ValueError, "Duplicated clock group"):
            audit(self.run)

    def test_tool_violation_blocks_even_if_detailed_checks_are_clean(self):
        (self.reports / "ddr_diagnostic_top.rtr").write_text("Design Summary : Some Constraints Violated.\n")
        self.assertEqual(audit(self.run)["blockers"], ["PDS_REPORTED_VIOLATIONS"])

    def test_missing_fast_report_is_not_a_waiver(self):
        (self.reports / "report_db/report_timing_fast_hold.db").unlink()
        with self.assertRaises(FileNotFoundError):
            audit(self.run)

    def test_replaced_manifest_is_rejected(self):
        manifest = self.run / "input_manifest.json"
        manifest.write_bytes(manifest.read_bytes() + b"\n")
        with self.assertRaises(ValueError):
            audit(self.run)

    def test_cdc_clock_inventory_keeps_critical_findings(self):
        self.cdc_reports()
        result = audit(self.run, diagnostic_cdc=True)
        cdc = result["diagnostic_cdc"]
        self.assertEqual(len(cdc["clock_loads_by_corner"]["fast"]), 29)
        self.assertEqual(cdc["synthesis_findings"][0]["Startpoint"], "mem_dq[0]")
        self.assertEqual(cdc["signoff"], "NOT_GRANTED")
        self.assertEqual(result["blockers"], ["SYNTHESIS_CDC_CRITICAL"])

    def test_cdc_missing_fast_clock_load_is_rejected(self):
        self.cdc_reports(omit="diagnostic/ready_stretch/release_pipe[2]")
        with self.assertRaisesRegex(ValueError, "fast: missing stages.*ready_stretch"):
            audit(self.run, diagnostic_cdc=True)

    def test_cdc_load_on_wrong_clock_is_rejected(self):
        self.cdc_reports(wrong_clock="diagnostic/start_sync/sync_pipe[0]")
        with self.assertRaisesRegex(ValueError, "wrong clocks.*start_sync"):
            audit(self.run, diagnostic_cdc=True)
