"""Read final PDS 2025.2 DDR-only timing reports. Never author constraints."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import sys
import xml.etree.ElementTree as ET


CHECKS = ("setup", "hold", "recovery", "removal", "mpw")
COVERAGE = {
    "no_clock", "unexpandable_clocks", "no_input_delay", "no_output_delay",
    "partial_input_delay", "partial_output_delay", "io_min_max_delay_consistency",
    "input_delay_assigned_to_clock", "loops", "latch_loops",
}
DIAGNOSTIC_SYNC = {
    "sys_clk": {
        "sync_pipe": ("lock_sync", "cal_sync", "link_sync", "reply_sync", "pass_sync",
                      "probe_error_sync", "bus_error_sync"),
        "release_pipe": ("ready_stretch",),
    },
    "ddrphy_clkin": {
        "sync_pipe": ("challenge_sync", "start_sync", "stop_sync"),
        "release_pipe": ("user_reset", "ready_sync"),
    },
}


class ReportEvidence:
    def __init__(self, root):
        self.root = root
        self.hashes = {}

    def read(self, path):
        content = (self.root / path).read_bytes()
        self.hashes[path] = hashlib.sha256(content).hexdigest()
        return content

    def table(self, name):
        path = f"prj_tasks/pnr_1/report_timing/report_db/{name}.db"
        tables = ET.fromstring(self.read(path)).findall(f"table[@id='{name}']")
        if len(tables) != 1:
            raise ValueError(f"Expected one table for {name}")
        table = tables[0]
        headings = tuple(cell.text for cell in table.findall("column_headers/data"))
        rows = [tuple(cell.text for cell in row.findall("data")) for row in table.findall("row")]
        if not headings or not rows or any(len(row) != len(headings) for row in rows):
            raise ValueError(f"Empty or inconsistent table: {name}")
        return headings, rows


def count(value):
    if value is None or re.fullmatch(r"[0-9]+", value) is None:
        raise ValueError(f"Invalid report count: {value!r}")
    return int(value)


def slack(value):
    result = float(value)
    if not math.isfinite(result):
        raise ValueError(f"Invalid report slack: {value!r}")
    return result


def audit_diagnostic_cdc(evidence):
    expected = {
        f"diagnostic/{module}/{pipe}[{stage}]": clock
        for clock, pipes in DIAGNOSTIC_SYNC.items()
        for pipe, modules in pipes.items()
        for module in modules
        for stage in range(2 if pipe == "sync_pipe" else 3)
    }
    clocks = {}
    for corner in ("slow", "fast"):
        name = f"report_clock_network_{corner}"
        table = ET.fromstring(evidence.read(
            f"prj_tasks/pnr_1/report_timing/report_db/{name}.db"
        )).find(f"table[@id='{name}']")
        if table is None:
            raise ValueError(f"Missing table: {name}")
        stages = clocks[corner] = {}

        def walk(parent, clock=None):
            for row in parent.findall("row"):
                text = row.findtext("data", "")
                heading = re.match(r"^(\S+) \([0-9.]+MHZ\) \(drive \d+ loads\)", text)
                active = heading[1] if heading else clock
                pin = re.match(r"^(diagnostic/[^/]+/(?:sync|release)_pipe\[\d+\])"
                               r"/[^/]+/CLK \(", text)
                if pin:
                    key = pin[1]
                    if key in stages:
                        raise ValueError(f"Duplicate clock load {key} in {name}")
                    stages[key] = active
                walk(row, active)

        walk(table)
        if stages != expected:
            missing = sorted(expected.keys() - stages.keys())
            extra = sorted(stages.keys() - expected.keys())
            wrong = sorted(key for key in stages.keys() & expected.keys() if stages[key] != expected[key])
            raise ValueError(f"{name}: missing stages {missing}, extra stages {extra}, wrong clocks {wrong}")

    name = "synthesize_report_cdc_summary"
    table = ET.fromstring(evidence.read(
        f"prj_tasks/syn_1/synthesize/report_db/{name}.db"
    )).find(f"table[@id='{name}']")
    fields = ("Severity", "CDC ID", "Description", "Exception", "Startpoint", "Endpoint", "Category")
    if table is None or tuple(d.text for d in table.findall("column_headers/data")) != fields:
        raise ValueError("Invalid synthesis CDC summary")
    findings = []
    for row in table.iter("row"):
        cells = tuple(d.text for d in row.findall("data"))
        if len(cells) != len(fields):
            raise ValueError("Invalid synthesis CDC row")
        if not cells[1]:
            if any(cells[2:]):
                raise ValueError("Synthesis CDC row without a check ID")
            continue
        if not all(cells) or not re.fullmatch(r"CDC-\d+", cells[1]):
            raise ValueError("Unrecognized synthesis CDC finding")
        findings.append(dict(zip(fields, cells)))
    return {
        "clock_loads_by_corner": clocks,
        "synthesis_findings": findings,
        "critical_findings": sum(item["Severity"].casefold() == "critical" for item in findings),
        "signoff": "NOT_GRANTED",
        "scope": "Clock-load inventory and synthesis findings; no interstage delay, MTBF, PHY timing or CDC signoff.",
    }


def audit(root, *, diagnostic_cdc=False):
    evidence = ReportEvidence(root)
    manifest = json.loads(evidence.read("input_manifest.json"))
    mapped = json.loads(evidence.read("result.json"))
    implemented = json.loads(evidence.read("implementation_result.json"))
    if (
        manifest.get("tool_version") != "2025.2"
        or manifest.get("target") != "DdrDiagnostic" or manifest.get("stage") != "Map"
        or manifest.get("project", {}).get("top") != "ddr_diagnostic_top"
        or mapped.get("target") != "DdrDiagnostic" or mapped.get("stage") != "Map"
        or mapped.get("passed") is not True
        or implemented.get("map_manifest_sha256", "").lower() != evidence.hashes["input_manifest.json"]
        or implemented.get("placement_routing_completed") is not True
        or implemented.get("report_completed") is not True
        or implemented.get("bitstream_generated") is not False
        or implemented.get("programmed_hardware") is not False
    ):
        raise ValueError("Expected a mapped and routed PDS 2025.2 DDR-only diagnostic snapshot")

    # The tool's overall status can record a violation outside the five detailed checks.
    rtr = evidence.read("prj_tasks/pnr_1/report_timing/ddr_diagnostic_top.rtr")
    verdict = re.findall(rb"(?m)^Design Summary\s*:\s*(All Constraints Met|Some Constraints Violated)\.\s*$", rtr)
    if len(verdict) != 1:
        raise ValueError("Missing or ambiguous final PDS design summary")

    corners = {}
    blockers = []
    if verdict[0] != b"All Constraints Met":
        blockers.append("PDS_REPORTED_VIOLATIONS")
    for corner in ("slow", "fast"):
        checks = corners[corner] = {}
        for check in CHECKS:
            name = f"report_timing_{corner}_{check}"
            headings, rows = evidence.table(name)
            if check == "mpw":
                expected = ("Clock", "WPWS", "TPWS", "Failing End Point", "Total End Point")
            else:
                margin = ("WHS(ns)", "THS(ns)") if check in ("hold", "removal") else ("WNS(ns)", "TNS(ns)")
                expected = ("Launch Clock", "Capture Clock", *margin, "Failing Endpoints", "Total Endpoints")
            if headings != expected:
                raise ValueError(f"Unexpected headers in {name}: {headings}")
            groups = []
            clock_groups = set()
            for row in rows:
                *clocks, worst_text, total_text, failures_text, endpoints_text = row
                if not all(clocks):
                    raise ValueError(f"Missing clock in {name}")
                key = tuple(clocks)
                if key in clock_groups:
                    raise ValueError(f"Duplicated clock group in {name}: {key}")
                clock_groups.add(key)
                worst, total = slack(worst_text), slack(total_text)
                failures, endpoints = count(failures_text), count(endpoints_text)
                if not endpoints or failures > endpoints:
                    raise ValueError(f"Invalid endpoint counts in {name}")
                groups.append({
                    "clocks": clocks, "worst_slack_ns": worst, "failing_endpoints": failures,
                    "total_endpoints": endpoints,
                    "violated": worst < 0 or total < 0 or failures > 0,
                })
            failing = [group for group in groups if group["violated"]]
            checks[check] = {
                "worst_slack_ns": min(group["worst_slack_ns"] for group in groups),
                "checked_groups": len(groups),
                "groups": groups,
                "failing_groups": failing,
            }
            if failing:
                blockers.append(f"{corner}_{check}")

    headings, rows = evidence.table("check_timing_summary")
    if headings != ("Check", "Number of Issues") or any(not row[0] for row in rows):
        raise ValueError("Invalid timing coverage headers or check")
    coverage = {key: count(value) for key, value in rows}
    if not COVERAGE <= coverage.keys() or len(coverage) != len(rows):
        raise ValueError("Missing or duplicated timing coverage check")
    blockers += [f"coverage_{key}" for key in sorted(COVERAGE) if coverage[key]]
    cdc_result = audit_diagnostic_cdc(evidence) if diagnostic_cdc else None
    if cdc_result and cdc_result["critical_findings"]:
        blockers.append("SYNTHESIS_CDC_CRITICAL")
    return {
        "run": root.name,
        "pds_verdict": verdict[0].decode("ascii"),
        "report_status": "FAIL" if blockers else "NO_REPORTED_FAILURE",
        "blockers": blockers,
        "timing_signoff": "NOT_GRANTED",
        "scope": "Report-only; no approval of clock relationships, exceptions, external windows, CDC or board signoff.",
        "corners": corners,
        "coverage": coverage,
        **({"diagnostic_cdc": cdc_result} if diagnostic_cdc else {}),
        "inputs_sha256": evidence.hashes,
        "auditor_sha256": hashlib.sha256(Path(__file__).read_bytes()).hexdigest(),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path, help="Existing DDR-only Map/P&R snapshot")
    parser.add_argument("--out", type=Path, help="Save to a new file; never overwrite evidence")
    parser.add_argument("--diagnostic-cdc", action="store_true",
                        help="Check DDR diagnostic clock loads and record synthesis CDC findings")
    args = parser.parse_args()
    try:
        result = audit(args.run, diagnostic_cdc=args.diagnostic_cdc)
        text = json.dumps(result, indent=2) + "\n"
        if args.out:
            with args.out.open("x", encoding="utf-8") as output:
                output.write(text)
        else:
            print(text, end="")
    except (OSError, ValueError, TypeError, AttributeError, ET.ParseError) as error:
        print(f"DDR report audit incomplete: {error}", file=sys.stderr)
        return 2
    return 1 if result["blockers"] else 0


if __name__ == "__main__":
    sys.exit(main())
