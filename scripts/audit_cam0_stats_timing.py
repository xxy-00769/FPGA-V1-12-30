"""Check expanded, unmodified-clock post-route reports for the CAM0 stats probe."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import xml.etree.ElementTree as ET


REPORTS = Path("prj_tasks/pnr_1/report_timing/report_db")
ROUTED = Path("prj_tasks/pnr_1/place_route/camera_front_stats_probe_pnr.adf")
CDC = Path("prj_tasks/syn_1/synthesize/report_db/synthesize_report_cdc_summary.db")
CORNERS = ("slow", "fast")
CHECKS = ("setup", "hold", "recovery", "removal", "mpw")
CTRL, PCLK = "stats_ctrl", "stats_pclk"


def table(root, name):
    matches = root.findall(f"table[@id='{name}']")
    if len(matches) != 1:
        raise ValueError(f"Expected exactly one table: {name}")
    headings = [cell.text for cell in matches[0].findall("column_headers/data")]
    rows = [[cell.text for cell in row.findall("data")] for row in matches[0].findall("row")]
    if not rows or not headings or any(len(row) != len(headings) for row in rows):
        raise ValueError(f"Missing or invalid rows: {name}")
    return [dict(zip(headings, row)) for row in rows]


def stage_pin(chain, stage, pin):
    return f"{chain}[{stage}]/opit_0_inv/{pin}"


def expected_paths(check):
    request = "stats/request_sync/sync_pipe"
    sampled = "stats/sampled_sync/sync_pipe"
    control_reset = "ctrl_reset/release_pipe"
    pixel_reset = "pixel_reset/release_pipe"
    if check in ("setup", "hold"):
        return [
            (stage_pin(chain, stage, "CLK"), stage_pin(chain, stage + 1, "D"), clock, clock)
            for chain, clock, edges in ((request, PCLK, 1), (sampled, CTRL, 1),
                                        (control_reset, CTRL, 2), (pixel_reset, PCLK, 2))
            for stage in range(edges)
        ] + [
            ("stats/request_token/opit_0_inv_L5Q/CLK", stage_pin(request, 0, "D"), CTRL, PCLK),
            ("stats/sampled_token/opit_0_inv/CLK", stage_pin(sampled, 0, "D"), PCLK, CTRL),
        ]
    return [
        ("por/reset_n/opit_0_L5Q_perm/CLK", stage_pin(chain, stage, "RS"), CTRL, clock)
        for chain, clock in ((control_reset, CTRL), (pixel_reset, PCLK))
        for stage in range(3)
    ] + [
        (stage_pin(chain, 2, "CLK"),
         f"stats/counters/ADDR_LOOP[0].DATA_LOOP[{block}].U_GTP_DRM18K/iGopDrm_inv/RST{port}[0]",
         clock, clock)
        for chain, port, clock in ((pixel_reset, "A", PCLK), (control_reset, "B", CTRL))
        for block in range(2)
    ]


def audit_paths(rows, check):
    fields = ("Start Point", "End Point", "Launch Clock", "Capture Clock")
    paths = {}
    for row in rows:
        key = tuple(row[field] for field in fields)
        if key in paths:
            raise ValueError(f"Duplicate path: {key}")
        paths[key] = row
    expected = expected_paths(check)
    if {key for key in paths if key[2] != key[3]} != {key for key in expected if key[2] != key[3]}:
        raise ValueError(f"Unexpected or missing cross-domain path in {check}")
    evidence = []
    for key in expected:
        if key not in paths:
            raise ValueError(f"Missing {check} path: {key}")
        row = paths[key]
        slack = float(row["Slack"])
        if row["Exception"] or not math.isfinite(slack) or slack < 0:
            raise ValueError(f"Unusable trial path: {check} {key}")
        evidence.append(dict(zip(fields, key)) | {
            "slack_ns": slack, "data_delay_ns": float(row["Data delay"]),
            "route_detail": row["Route delay"], "exception": None,
        })
    return evidence


def audit(source, replay):
    hashes = {}

    def read(relative, compare=False):
        data = (replay / relative).read_bytes()
        if compare and data != (source / relative).read_bytes():
            raise ValueError(f"Report replay unexpectedly changed {relative}")
        hashes[relative.as_posix()] = hashlib.sha256(data).hexdigest()
        return data

    read(ROUTED, compare=True)
    cdc = ET.fromstring(read(CDC, compare=True))
    findings = [data.text for data in cdc.findall(".//row/data")
                if data.text in ("CDC-3", "CDC-11")]
    if sorted(findings) != ["CDC-11", "CDC-3", "CDC-3"]:
        raise ValueError("Unexpected CAM0 probe CDC findings")
    for name in ("report_clock_interaction", "report_clock_network_slow", "report_clock_network_fast"):
        read(REPORTS / f"{name}.db", compare=True)
    name = "check_timing_summary"
    coverage = {row["Check"]: int(row["Number of Issues"])
                for row in table(ET.fromstring(read(REPORTS / f"{name}.db", compare=True)), name)}

    results = {}
    for corner in CORNERS:
        for check in CHECKS:
            name = f"report_timing_{corner}_{check}"
            summary = table(ET.fromstring(read(REPORTS / f"{name}.db", compare=True)), name)
            if check == "mpw":
                continue
            name = f"report_timing_{corner}_path_{check}"
            rows = table(ET.fromstring(read(REPORTS / f"{name}.db")), name)
            count = sum(int(row["Total Endpoints"]) for row in summary)
            if len(rows) != count:
                raise ValueError(f"{name}: expected {count} endpoint rows, got {len(rows)}")
            results[f"{corner}_{check}"] = {"reported_rows": count, "paths": audit_paths(rows, check)}
    return {
        "scope": "SYNTHETIC_20NS_18NS_PROBE_ONLY",
        "source": source.name, "replayed": replay.name, "coverage": coverage,
        "trial_cdc_findings": findings, "paths": results, "sha256": hashes,
        "arbitrary_phase_or_mtbf_signoff": "NOT_RUN", "board_signoff": "NOT_RUN",
        "bitstream_generated": False, "hardware_operated": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("replay", type=Path)
    args = parser.parse_args()
    report = args.replay / "cam0_stats_chain_audit.json"
    with report.open("x", encoding="utf-8") as stream:
        try:
            result = audit(args.source, args.replay)
        except (KeyError, OSError, TypeError, ValueError, ET.ParseError) as error:
            json.dump({"trial_path_audit": "FAIL", "error": str(error)}, stream, indent=2)
            print(error)
            return 1
        json.dump(result | {"trial_path_audit": "PASS"}, stream, indent=2)
    print(report)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
