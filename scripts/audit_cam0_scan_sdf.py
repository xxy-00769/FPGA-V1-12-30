"""Check the five legacy scan synchronizers against post-route netlists and SDF."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET

from audit_cam0_stats_timing import table


TOP = "hdmi_ddr_ov5640_top"
PNR = Path("prj_tasks/pnr_1")
CHAINS = (
    ("scan_start/session_to_pixel", "ddrphy_clkin", "pix_clk"),
    ("scan_start/start_to_pixel", "ddrphy_clkin", "pix_clk"),
    ("scan_start/stopped_to_core", "pix_clk", "ddrphy_clkin"),
    ("fram_buf/rd_buf/prefetch/frame_sync", "pix_clk", "ddrphy_clkin"),
    ("fram_buf/rd_buf/prefetch/line_sync", "pix_clk", "ddrphy_clkin"),
)
CORNERS = ("slow", "fast")
FF = re.compile(
    r'\(\* PAP_BLE_DEF="(?P<ble>[AB])" \*\)[ \t]+V_FFASYN /\* (?P<site>CLM[AS]_\d+_\d+) \*/ #\('
    r'[^;]+?\n[ \t]+\\(?P<name>\S+)/FF(?P<ff>\d+)/FF[ \t]+\([ \t]*\n(?P<ports>[^;]+)\);'
)
INSTANCE = re.compile(r"(?m)^[ \t]*\( INSTANCE ([^ ]+) \)$")
SDF_CELL = re.compile(r"(?m)^    \( CELL[ \t]*$")
PIN = re.compile(r"(?m)^[ \t]+\.(D|Q|CK) \(([^()]*)\)")


def stage(chain, index):
    return f"{chain}/sync_pipe[{index}]/opit_0_inv"


def sdf_values(text, arc):
    # PDS emits integer ps and annotates each point with rise/fall values.
    matches = re.findall(arc + r" \((-?\d+)\) \((-?\d+)\) \)", text)
    if len(matches) != 1:
        raise ValueError(f"Expected one SDF arc: {arc}")
    return [int(value) for value in matches[0]]


def digest(data):
    return hashlib.sha256(data).hexdigest().upper()


def read_export(run, hashes, name):
    data = (run / name).read_bytes()
    if digest(data) != hashes[name]:
        raise ValueError(f"Export changed: {name}")
    return data.decode("ascii").replace("\r\n", "\n")


def physical_chains(netlist, sdf, corner):
    if f"// {corner.title()} Corner" not in sdf or "(TIMESCALE    1 ps)" not in sdf:
        raise ValueError(f"Unexpected SDF timescale or process corner: {corner}")
    ffs = {ff["name"]: ff for ff in FF.finditer(netlist)}
    cells = {}
    for cell in SDF_CELL.split(sdf):
        instance = INSTANCE.search(cell)
        if instance:
            cells[instance[1].replace("\\", "")] = cell
    evidence = {}
    for chain, _, _ in CHAINS:
        source, sink = (ffs[stage(chain, i)] for i in (0, 1))
        launch, capture = (dict(PIN.findall(ff["ports"])) for ff in (source, sink))
        if (launch["Q"] != capture["D"] or launch["CK"] != capture["CK"] or
                netlist.count(launch["Q"]) != 2 or source["site"] != sink["site"]):
            raise ValueError(f"Unexpected stage clock, fanout, or placement: {chain}")
        launch_sdf, capture_sdf = (
            cells[f'{ff["name"]}/FF{ff["ff"]}/FF'] for ff in (source, sink)
        )
        clocks = tuple(sdf_values(cell, r"\( PORT CK") for cell in (launch_sdf, capture_sdf))
        if clocks[0] != clocks[1]:
            raise ValueError(f"Non-identical SDF clock pin delays: {chain}")
        evidence[chain] = {
            "tile": source["site"],
            "physical_ffs": [f'{ff["ble"]}/FF{ff["ff"]}' for ff in (source, sink)],
            "first_stage_fanout": 1,
            "local_clock_net": launch["CK"],
            "clock_port_rise_fall_ps": clocks[0],
            "launch_clk_q_rise_fall_ps": sdf_values(launch_sdf, r"\( IOPATH CK Q"),
            "interstage_d_port_rise_fall_ps": sdf_values(capture_sdf, r"\( PORT D"),
            "capture_setup_hold_ps": {
                edge: sdf_values(capture_sdf, rf"\( SETUPHOLD \({edge} D\) \(posedge CK\)")
                for edge in ("posedge", "negedge")
            },
        }
    return evidence


def first_stage_paths(run, corner, check):
    name = f"report_timing_{corner}_path_{check}"
    data = (run / PNR / "report_timing/report_db" / f"{name}.db").read_bytes()
    paths = table(ET.fromstring(data), name)
    evidence = {}
    for chain, launch, capture in CHAINS:
        rows = [row for row in paths if (row["Launch Clock"], row["Capture Clock"], row["End Point"])
                == (launch, capture, f"{stage(chain, 0)}/D")]
        if len(rows) != 1 or rows[0]["Exception"]:
            raise ValueError(f"Missing, ambiguous, or excepted first-stage {check}: {chain}")
        row = rows[0]
        evidence[chain] = {
            "start": row["Start Point"], "end": row["End Point"],
            "launch_clock": launch, "capture_clock": capture,
            "slack_ns": float(row["Slack"]), "data_delay_ns": float(row["Data delay"]),
            "exception": None,
        }
    return evidence, digest(data)


def audit(run):
    result = json.loads((run / "scan_sdf_result.json").read_text(encoding="utf-8-sig"))
    routed = PNR / "place_route" / f"{TOP}_pnr.adf"
    if digest((run / routed).read_bytes()) != result["routed_db_sha256"]:
        raise ValueError("Routed database no longer matches the replay")
    results, report_hashes = {}, {}
    for corner in CORNERS:
        hashes = result["export_sha256"]
        netlist = read_export(run, hashes, f"{corner}/{TOP}_sim.v")
        sdf = read_export(run, hashes, f"{corner}/{TOP}_sta.sdf")
        physical = physical_chains(netlist, sdf, corner)
        for check in ("setup", "hold"):
            paths, report_hashes[f"{corner}_{check}"] = first_stage_paths(run, corner, check)
            for chain, path in paths.items():
                physical[chain][f"first_stage_{check}"] = path
        results[corner] = physical
    return {
        "source_run": result["source_run"], "routed_db_sha256": result["routed_db_sha256"],
        "sta_report_sha256": report_hashes, "corners": results,
        "interstage_sta": "NOT_REPORTED_IN_INPUT", "metastability_signoff": "NOT_RUN",
        "timing_signoff": "NOT_SIGNED_OFF", "board_validation": "NOT_RUN",
        "bitstream_generated": False, "programmed_hardware": False,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run", type=Path)
    args = parser.parse_args()
    result = audit(args.run)
    path = args.run / "scan_sdf_chain_audit.json"
    with path.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, indent=2)
        stream.write("\n")
    print(path)


if __name__ == "__main__":
    main()
