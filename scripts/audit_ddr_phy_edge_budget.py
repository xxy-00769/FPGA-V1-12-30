"""Reconcile PDS DDR-only reset paths and evaluate frozen-path edge budgets."""
import argparse
from collections import Counter
from decimal import Decimal
from fractions import Fraction
import json
from math import gcd, lcm
from pathlib import Path
import xml.etree.ElementTree as ET

from audit_ddr_diagnostic_reports import ReportEvidence


REPORTS = "prj_tasks/pnr_1/report_timing/report_db"
CHECKS = ("recovery", "removal")
KINDS = ("ddc_training", "ddc_dqs", "iserdes_dqs", "dm_lrs", "dll_rs")
TOLERANCE_NS = Decimal("0.004")


def cells(element, selector="data"):
    return tuple((node.text or "").strip() for node in element.findall(selector))


def classify(start, end):
    if "/ddrphy_dqs_training_rstn/" in start and end.endswith("/RST_TRAINING_N"):
        return "ddc_training"
    if "/ddrphy_dqs_rst/" in start:
        if end.endswith(("/RST_DQS", "/RST")) and (".u_ddc_" in end or "/u_ddc_" in end):
            return "ddc_dqs"
        if "/u_outbuft_dm/" in end and end.endswith("/RESET"):
            return "dm_lrs"
        if "_GTP_ISERDES/" in end and end.endswith("/RESET"):
            return "iserdes_dqs"
    if "/ddrphy_dll_rst_rg/" in start and "/u_dll_rst_sync/" in end and end.endswith("/RS"):
        return "dll_rs"
    return None


def parse_detail(element, row, kind, check):
    detail = element.find("general_container")
    launch = [cells(line) for line in detail.findall("table_container/table[@id='arrival']/row")]
    capture = [cells(line) for line in detail.findall("table_container/table[@id='require']/row")]
    launch_edge, capture_edge = Decimal(launch[0][2]), Decimal(capture[0][2])
    launch_latency, capture_latency = map(Decimal, (row["Launch Clock Delay"], row["Capture Clock Delay"]))
    cpr, skew = map(Decimal, (row["Clock Pessimism Removal"], row["Clock Skew"]))
    logic, route = (Decimal(row[name].split()[0]) for name in ("Logic delay", "Route delay"))
    terms = {line[0]: Decimal(line[2]) for line in capture if line[0] in (
        "clock uncertainty", "Recovery time", "Removal time"
    )}
    check_term = terms[f"{check.title()} time"]
    uncertainty = terms.get("clock uncertainty", Decimal(0))
    arrive = launch_edge + launch_latency + logic + route
    require = capture_edge + capture_latency + cpr + uncertainty + check_term
    reported = Decimal(row["Slack"])
    normalized = require - arrive if check == "recovery" else arrive - require
    if (abs(reported - normalized) > TOLERANCE_NS or
        abs(skew - (capture_latency - launch_latency + cpr)) > TOLERANCE_NS):
        raise ValueError(f"Path arithmetic discrepancy: {row['End Point']}")
    source_pin = next(line[0] for line in reversed(launch) if line[-1] == row["Start Point"])
    capture_pin = next(line[0] for line in reversed(capture) if line[-1] and line[0])
    return {
        "kind": kind, "check": check, "start": row["Start Point"], "end": row["End Point"],
        "source_pin": source_pin, "end_pin": launch[-1][0], "capture_pin": capture_pin,
        "from_clock": row["Launch Clock"], "to_clock": row["Capture Clock"],
        "clock_edges": row["Clock Edges"], "data_edge": launch[-1][4],
        "launch_edge_ns": launch_edge, "capture_edge_ns": capture_edge,
        "launch_clock_delay_ns": launch_latency, "capture_clock_delay_ns": capture_latency,
        "skew_ns": skew, "clock_pessimism_removal_ns": cpr, "clock_uncertainty_ns": uncertainty,
        "signed_check_term_ns": check_term, "data_logic_ns": logic, "data_route_ns": route,
        "data_arrival_ns": arrive, "data_required_ns": require, "slack_ns": reported,
        "exception": row["Exception"],
    }


def paths(evidence, corner, check):
    name = f"report_timing_{corner}_path_{check}"
    table = ET.fromstring(evidence.read(f"{REPORTS}/{name}.db")).find(f"table[@id='{name}']")
    headers = cells(table, "column_headers/data")
    summary = evidence.table(f"report_timing_{corner}_{check}")[1]
    expected = {(a, b): int(fail) for a, b, _, _, fail, _ in summary if int(fail)}
    counts = Counter()
    selected = []
    for element in table.findall("row"):
        row = dict(zip(headers, cells(element), strict=True))
        kind = classify(row["Start Point"], row["End Point"])
        if Decimal(row["Slack"]) < 0:
            counts[row["Launch Clock"], row["Capture Clock"]] += 1
            if kind is None or row["Exception"]:
                raise ValueError(f"Unclassified or excepted failed {corner} {check} path: {row}")
        if kind:
            selected.append(parse_detail(element, row, kind, check))
    if counts != expected:
        raise ValueError(f"Incomplete negative path detail: {corner} {check}: {counts} != {expected}")
    return selected


def edge_gap(period_a, period_b, capture_phase=Fraction(0)):
    """Smallest strictly later capture edge over the rational clock supercycle."""
    scale = lcm(period_a.denominator, period_b.denominator)
    step = Fraction(gcd(int(period_a * scale), int(period_b * scale)), scale)
    return capture_phase % step or step


def project_frequency(mhz, corners):
    tck = 1000 / mhz
    user_period = 4 * tck
    region_to_io = edge_gap(user_period, tck)
    ref_to_io_falling = edge_gap(Fraction(20), tck, tck / 2)
    result = {}
    for corner, paths_of_kind in corners.items():
        training, dqs_recovery, dqs_removal = (
            paths_of_kind[key]["worst"] for key in ("recovery/ddc_training", "recovery/ddc_dqs", "removal/ddc_dqs")
        )
        pairs = (
            (training, "ddrphy_clkin", "rise-rise", 2500, region_to_io),
            (dqs_recovery, "sys_clk", "rise-fall", 1250, ref_to_io_falling),
            (dqs_removal, "sys_clk", "rise-rise", 0, Fraction(0)),
        )
        values = []
        for path, clock, edges, old_gap_ps, new_gap in pairs:
            if (path["from_clock"] != clock or path["clock_edges"] != edges or
                path["capture_edge_ns"] - path["launch_edge_ns"] != Decimal(old_gap_ps) / 1000 or
                (old_gap_ps and not path["to_clock"].startswith("ioclk")) or
                (not old_gap_ps and path["to_clock"] != "ddrphy_clkin")):
                raise ValueError("Baseline edge relation is not the one modeled by this sweep")
            values.append(Fraction(path["slack_ns"]) + new_gap - Fraction(old_gap_ps, 1000))
        result[corner] = dict(zip(("training_recovery", "ordinary_dqs_recovery", "ordinary_dqs_removal"),
                                  (round(float(v), 3) for v in values), strict=True))
    return {
        "ck_mhz": round(float(mhz), 6), "ck_period_ns": round(float(tck), 6),
        "ui_period_ns": round(float(user_period), 6), "x32_peak_mb_per_second": round(float(mhz * 8), 3),
        "ref_rise_to_ioclk_fall_gap_ns": round(float(ref_to_io_falling), 6),
        "projected_path_slack_ns": result,
    }


def audit(run):
    evidence = ReportEvidence(run / "replay")
    corners = {}
    for corner in ("slow", "fast"):
        groups = corners[corner] = {}
        for check in CHECKS:
            rows = paths(evidence, corner, check)
            for kind in KINDS:
                selected = [row for row in rows if row["kind"] == kind]
                if not selected:
                    continue
                groups[f"{check}/{kind}"] = {
                    "reported_paths": len(selected), "failed_paths": sum(row["slack_ns"] < 0 for row in selected),
                    "worst": min(selected, key=lambda row: row["slack_ns"]), "paths": selected,
                }
        for check in CHECKS:
            for kind in ("ddc_training", "ddc_dqs", "dm_lrs", "dll_rs"):
                if f"{check}/{kind}" not in groups:
                    raise ValueError(f"Missing representative {corner} {check} {kind} path")
        for kind in ("ddc_training", "ddc_dqs"):
            recovery = groups[f"recovery/{kind}"]["worst"]["slack_ns"]
            removal = groups[f"removal/{kind}"]["worst"]["slack_ns"]
            groups[f"uniform_{kind}_arrival_shift_ns"] = {
                "minimum_from_removal": -removal, "maximum_from_recovery": recovery,
                "possible": -removal <= recovery,
            }
    return {
        "scope": "Routed-report reconciliation and frozen-path arithmetic, not rerouted or retimed STA",
        "timing_signoff": "NOT_GRANTED", "corners": corners,
        "frequency_assumptions": "50 MHz reference, zero nominal phase, CK/4 UI, frozen latency and check terms",
        "frequency_sweep": [project_frequency(mhz, corners) for mhz in (
            Fraction(400), Fraction(1000, 3), Fraction(300), Fraction(800, 3)
        )],
        "report_sha256": evidence.hashes,
    }


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("run", type=Path)
    args = cli.parse_args()
    result = audit(args.run)
    out = args.run / "edge_budget.json"
    with out.open("x", encoding="utf-8") as target:
        json.dump(result, target, indent=2, default=float)
        target.write("\n")
    print(out)


if __name__ == "__main__":
    main()
