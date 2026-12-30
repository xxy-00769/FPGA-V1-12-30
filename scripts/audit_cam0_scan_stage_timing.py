"""Audit exact synchronizer legs in routed CAM0 PDS reports."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import xml.etree.ElementTree as ET

from audit_cam0_stats_timing import table


REPORTS = Path("prj_tasks/pnr_1/report_timing/report_db")
EXCEPTIONS = REPORTS.parent / "hdmi_ddr_ov5640_top_exception.rtr"
CHAINS = {
    "scan_start/session_to_pixel": "pix_clk",
    "scan_start/start_to_pixel": "pix_clk",
    "scan_start/stopped_to_core": "ddrphy_clkin",
    "fram_buf/rd_buf/prefetch/frame_sync": "ddrphy_clkin",
    "fram_buf/rd_buf/prefetch/line_sync": "ddrphy_clkin",
}
ROW_DEADLINE_CHAINS = {
    chain: clock for chain, clock in CHAINS.items() if chain.startswith("scan_start/")
} | {
    "fram_buf/rd_buf/prefetch/request_sync": "ddrphy_clkin",
    "fram_buf/rd_buf/prefetch/ack_sync": "pix_clk",
    "fram_buf/rd_buf/prefetch/missed_sync": "ddrphy_clkin",
}
WRITE_PREFIX = "fram_buf/wr_buf"
WRITER_CLOCK = "cmos1_pclk_16bit"
DDR_CLOCK = "ddrphy_clkin"
WRITE_ROW_CHAINS = {
    f"{WRITE_PREFIX}/link/to_writer": WRITER_CLOCK,
    f"{WRITE_PREFIX}/link/to_core": DDR_CLOCK,
    **{
        f"{WRITE_PREFIX}/lines/token[{i}].to_{side}": clock
        for i in range(2)
        for side, clock in (("writer", WRITER_CLOCK), ("core", DDR_CLOCK))
    },
}
SCCB_CHAIN = "cmos1_8_16bit/config_level"
WR_ROWS_CHAINS = ROW_DEADLINE_CHAINS | WRITE_ROW_CHAINS | {SCCB_CHAIN: "cmos1_pclk"}
WR_ROWS_LAUNCH = {
    "scan_start/session_to_pixel": ("scan_start/session", DDR_CLOCK),
    "scan_start/start_to_pixel": ("scan_start/start_held", DDR_CLOCK),
    "scan_start/stopped_to_core": ("scan_start/idle_pipe[3]", "pix_clk"),
    "fram_buf/rd_buf/prefetch/request_sync": ("fram_buf/rd_buf/prefetch/request", "pix_clk"),
    "fram_buf/rd_buf/prefetch/ack_sync": ("fram_buf/rd_buf/prefetch/ack", DDR_CLOCK),
    "fram_buf/rd_buf/prefetch/missed_sync": ("fram_buf/rd_buf/prefetch/deadline_missed", "pix_clk"),
    f"{WRITE_PREFIX}/link/to_writer": (f"{WRITE_PREFIX}/link/request", DDR_CLOCK),
    f"{WRITE_PREFIX}/link/to_core": (f"{WRITE_PREFIX}/link/idle_pipe[2]", WRITER_CLOCK),
    **{
        f"{WRITE_PREFIX}/lines/token[{i}].to_{side}": (f"{WRITE_PREFIX}/lines/{source}[{i}]", clock)
        for i in range(2)
        for side, source, clock in (("writer", "ack", DDR_CLOCK), ("core", "request", WRITER_CLOCK))
    },
    SCCB_CHAIN: ("coms1_reg_config/reg_conf_done_reg", "sccb1_step"),
}
PROFILES = {"legacy": CHAINS, "row_deadline": ROW_DEADLINE_CHAINS, "wr_rows": WR_ROWS_CHAINS}


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest().upper()


def stage_pins(chains, stage, pin):
    return {
        f"{chain}/sync_pipe[{stage}]/{suffix}/{pin}": chain
        for chain in chains
        for suffix in ("opit_0", "opit_0_inv")
    }


def path_details(node, name, chain, row):
    start, end = row["Start Point"], row["End Point"]
    slack = float(row["Slack"])
    if row["Exception"] or not math.isfinite(slack):
        raise ValueError(f"{name}: invalid or excepted path: {chain}: {row}")
    launch_q = f"{start.removesuffix('/CLK')}/Q"
    capture_clk = f"{end.removesuffix('/D')}/CLK"
    arrival = node.find("./general_container/table_container/table[@id='arrival']")
    required = node.find("./general_container/table_container/table[@id='require']")
    if arrival is None or required is None:
        raise ValueError(f"{name}: missing timing detail: {chain}")
    leg = [[cell.text for cell in step.findall("data")] for step in arrival.findall("row")]
    q = [i for i, step in enumerate(leg) if len(step) == 6 and step[5] == launch_q]
    d = [i for i, step in enumerate(leg) if len(step) == 6 and step[5] == end]
    clk_locations = [
        cells[0].text
        for step in required.findall("row")
        if len(cells := step.findall("data")) == 6 and cells[5].text == capture_clk
    ]
    if (len(q) != 1 or len(d) != 1 or q[0] >= d[0] or not leg[q[0]][0] or not leg[d[0]][0]
            or len(clk_locations) != 1 or not clk_locations[0]):
        raise ValueError(f"{name}: missing exact routed Q, D or capture clock location: {chain}")
    return {
        "launch_clock_pin": start,
        "launch_data_pin": launch_q,
        "capture_clock_pin": capture_clk,
        "capture_clock_location": clk_locations[0],
        "capture_data_pin": end,
        "slack_ns": slack,
        "data_delay_ns": float(row["Data delay"]),
        "route_delay": row["Route delay"],
        "exception": None,
        "physical_leg": leg[q[0]:d[0]+1],
    }


def scan_details(path, name, chains=CHAINS, first_launch=None):
    first_launch = first_launch or {}
    targets = stage_pins(chains, 1, "D")
    first_targets = stage_pins(first_launch, 0, "D")
    first_stage_clocks = stage_pins(chains, 0, "CLK")
    found = {}
    first_found = {}
    headers = []
    count = 0
    exception_count = 0
    stack = []
    for event, node in ET.iterparse(path, events=("start", "end")):
        if event == "start":
            stack.append(node)
            continue
        if len(stack) == 3 and stack[1].get("id") == name:
            if node.tag == "column_headers":
                headers = [cell.text for cell in node.findall("data")]
            elif node.tag == "row":
                count += 1
                cells = [cell.text for cell in node.findall("data")]
                if not headers or len(headers) != len(cells):
                    raise ValueError(f"{name}: incomplete path row")
                row = dict(zip(headers, cells))
                end = row["End Point"]
                exception_count += bool(row["Exception"])
                if end in targets:
                    chain = targets[end]
                    clock = chains[chain]
                    if chain in found or first_stage_clocks.get(row["Start Point"]) != chain or (
                        row["Launch Clock"], row["Capture Clock"], row["Clock Edges"]
                    ) != (clock, clock, "rise-rise"):
                        raise ValueError(f"{name}: unexpected interstage path: {chain}: {row}")
                    path_data = path_details(node, name, chain, row)
                    leg = path_data["physical_leg"]
                    if len(leg) != 3 or leg[1][1] != "net (fanout=1)":
                        raise ValueError(f"{name}: no direct Q-to-D leg with fanout one: {chain}")
                    found[chain] = path_data | {
                        "clock": clock,
                        "first_stage_q_fanout": 1,
                    }
                if end in first_targets:
                    chain = first_targets[end]
                    launch, source_clock = first_launch[chain]
                    source_cell, primitive, pin = row["Start Point"].rsplit("/", 2)
                    if (chain in first_found or source_cell != launch or not primitive.startswith("opit_")
                            or pin != "CLK" or (
                                row["Launch Clock"], row["Capture Clock"], row["Clock Edges"]
                            ) != (source_clock, chains[chain], "rise-rise")):
                        raise ValueError(f"{name}: unexpected first-stage path: {chain}: {row}")
                    first_found[chain] = path_details(node, name, chain, row) | {
                        "launch_clock": source_clock,
                        "capture_clock": chains[chain],
                    }
            stack[1].remove(node)
        stack.pop()
    if found.keys() != chains.keys():
        raise ValueError(f"{name}: missing {sorted(chains.keys() - found.keys())}; reports {count} paths")
    if first_found.keys() != first_launch.keys():
        raise ValueError(f"{name}: missing first stages {sorted(first_launch.keys() - first_found.keys())}")
    for chain, first in first_found.items():
        if first["capture_data_pin"].removesuffix("/D") != found[chain]["launch_data_pin"].removesuffix("/Q"):
            raise ValueError(f"{name}: first-stage D and interstage launch Q are not the same register: {chain}")
    return {"reported_paths": count, "reported_paths_with_exceptions": exception_count,
            "paths": found, "first_stage_paths": first_found}


def route_coverage(run):
    name = "check_timing_summary"
    root = ET.parse(run / REPORTS / f"{name}.db").getroot()
    coverage = {row["Check"]: int(row["Number of Issues"]) for row in table(root, name)}
    if not {"no_clock", "no_input_delay", "no_output_delay", "unexpandable_clocks"} <= coverage.keys():
        raise ValueError("Missing timing coverage categories")
    return coverage


def check_exceptions(run):
    text = (run / EXCEPTIONS).read_text(encoding="utf-8-sig")
    headers = re.findall(r"^\| Exception type\s*:\s*(\S+)\s*$", text, flags=re.M)
    counts = re.findall(r"^No such exception path\.$", text, flags=re.M)
    if len(headers) != 24 or len(counts) != len(headers):
        raise ValueError("Expected both corners' 24 empty PDS exception report sections")
    return len(headers)


def audit(run):
    inputs = json.loads((run / "scan_stage_timing_inputs.json").read_text(encoding="utf-8-sig"))
    profile = inputs.get("chain_profile", "legacy")
    chains = PROFILES[profile]
    first_launch = WR_ROWS_LAUNCH if profile == "wr_rows" else None
    source = run.parent / inputs["source_run"]
    log = (run / "scan_stage_timing_replay.log").read_text(encoding="utf-8-sig")
    if re.findall(r'^Process "([^"]+)" started\.', log, flags=re.M) != ["Report Timing"] or (
        "CAM0_SCAN_STAGE_TIMING_REPLAY_COMPLETE" not in log or re.search(r"^[EF]:", log, flags=re.M)
    ):
        raise ValueError("Replay did not complete an isolated timing report action")
    for relative, expected in inputs["source_sha256"].items():
        if sha256(source / relative) != expected or (
            relative != "iq_cam0.pds" and sha256(run / relative) != expected
        ):
            raise ValueError(f"Physical/timing baseline changed: {relative}")
    for relative, expected in inputs.get("verifier_sha256", {}).items():
        if sha256(run / relative) != expected:
            raise ValueError(f"Replay scripts changed: {relative}")
    manifest = json.loads((source / "input_manifest.json").read_text(encoding="utf-8-sig"))
    input_hashes = {entry["path"]: entry["sha256"] for entry in manifest["project"]["inputs"]}
    if not input_hashes or len(input_hashes) != len(manifest["project"]["inputs"]):
        raise ValueError("Missing or duplicate build inputs")
    for relative, expected in input_hashes.items():
        if sha256(source / relative) != expected or sha256(run / relative) != expected:
            raise ValueError(f"Project input changed: {relative}")

    settings = ET.parse(run / REPORTS / "report_timing_settings.db").getroot()
    timing_options = {
        row[0].text: row[1].text
        for row in settings.findall(".//table/row") if len(row.findall("data")) == 2
    }
    if (timing_options["Total Number of Paths (-max_path)"] != str(inputs["max_path"])
            or timing_options["Path Delay Type (-delay_type)"] != "min_max"
            or timing_options["Report Exception"] != "true"):
        raise ValueError("Timing report options differ from the intended dual-delay coverage")

    checks = {}
    for corner in ("slow", "fast"):
        for kind in ("setup", "hold"):
            check = f"{corner}_{kind}"
            summary = f"report_timing_{check}"
            rows = table(ET.parse(run / REPORTS / f"{summary}.db").getroot(), summary)
            expected_count = sum(int(row["Total Endpoints"]) for row in rows)
            name = f"report_timing_{corner}_path_{kind}"
            details = run / REPORTS / f"{name}.db"
            entry = scan_details(details, name, chains, first_launch)
            if entry["reported_paths"] != expected_count:
                raise ValueError(f"{name}: {entry['reported_paths']} paths, expected {expected_count}")
            checks[check] = entry | {"expected_endpoints": expected_count, "report_sha256": sha256(details)}

    margins = [path["slack_ns"] for entry in checks.values() for path in entry["paths"].values()]
    first_stage_counts = {
        check: sum(path["slack_ns"] < 0 for path in entry["first_stage_paths"].values())
        for check, entry in checks.items()
    }
    return {
        "source_run": inputs["source_run"],
        "sta_scope": {
            "legacy": "FIVE_EXACT_ROUTED_INTERSTAGE_PATHS_ONLY",
            "row_deadline": "SIX_EXACT_ROUTED_INTERSTAGE_PATHS_ONLY",
            "wr_rows": "SIX_READ_SIX_WRITE_AND_ONE_SCCB_EXACT_ROUTED_CHAINS",
        }[profile],
        "chain_count": len(chains),
        "interstage_slack": "PASS" if min(margins) >= 0 else "FAIL",
        "first_stage_timing_violations": first_stage_counts if first_launch else "NOT_CHECKED",
        "coverage": route_coverage(run),
        "empty_exception_sections": check_exceptions(run) if first_launch else "NOT_CHECKED",
        "baseline_artifacts_matched": len(inputs["source_sha256"]),
        "project_inputs_matched": len(input_hashes),
        "checks": checks,
        "original_routing_constraints_and_summaries_match": True,
        "first_stage_arbitrary_phase_and_mtbf_signoff": "NOT_RUN",
        "board_signoff": "NOT_RUN",
        "bitstream_generated": False,
        "hardware_operated": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    args = parser.parse_args()
    result_path = args.run / "scan_stage_timing_result.json"
    result = audit(args.run)
    with result_path.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, indent=2)
        stream.write("\n")
    print(result_path)
    return int(result["interstage_slack"] != "PASS")


if __name__ == "__main__":
    raise SystemExit(main())
