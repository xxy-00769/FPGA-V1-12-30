"""Budget the existing dual-camera layout; show why average load is not a deadline."""
import argparse
from fractions import Fraction
import hashlib
import json
from math import ceil
from pathlib import Path
import re
import subprocess
import sys


FRAME_WIDTH, FRAME_HEIGHT, CAPTURE_FPS = 1280, 720, 30
H_ACTIVE, V_ACTIVE, H_TOTAL, V_TOTAL, SCAN_HZ = 1920, 1080, 2200, 1125, 60
USER_CLOCK_HZ, FIFO_DEPTH = 100_000_000, 512
BYTES_PER_PIXEL, BYTES_PER_BEAT, BEATS_PER_BURST = 2, 32, 16
SOURCES = (
    "scripts/audit_dual_camera_service.py",
    "tests/test_dual_camera_service_audit.py",
)
EVIDENCE = (
    "project/video_core.json",
    "rtl/capture/camera_dvp_rx.v",
    "rtl/capture/camera_event_cdc.v",
    "rtl/display/dual_camera_scanout.v",
    "rtl/display/dual_camera_video_core.v",
    "rtl/memory/ddr_burst_arbiter.v",
    "rtl/memory/ddr_native_burst.v",
    "rtl/memory/display_row_mailbox.v",
    "rtl/memory/frame_row_reader.v",
    "build_runs/s4_video_pressure_sim_r1/sim/behav/run_behav_simulate.log",
    "build_runs/s4_cam0_line_service_sim_r4/modelsim.log",
)
TEST_COMMAND = [
    sys.executable, "-B", "-m", "unittest", "discover", "-s", "tests",
    "-p", "test_dual_camera_service_audit.py", "-v",
]


def budget(capture_pclk_hz, initial_fifo_events, stall_cycles):
    if capture_pclk_hz <= 0 or stall_cycles <= 0:
        raise ValueError("PCLK and stall cycles must be positive")
    if not 0 <= initial_fifo_events <= FIFO_DEPTH:
        raise ValueError(f"Initial FIFO occupancy must be in [0, {FIFO_DEPTH}]")

    burst_bytes = BYTES_PER_BEAT * BEATS_PER_BURST
    line_bytes = FRAME_WIDTH * BYTES_PER_PIXEL
    bursts_per_source_line = line_bytes // burst_bytes
    frame_bytes = line_bytes * FRAME_HEIGHT
    write_bursts_per_s = 2 * CAPTURE_FPS * FRAME_HEIGHT * bursts_per_source_line
    # The rear reader fetches full source width; the scanner then drops odd columns.
    read_bursts_per_s = SCAN_HZ * (FRAME_HEIGHT + FRAME_HEIGHT // 2) * bursts_per_source_line
    bursts_per_s = write_bursts_per_s + read_bursts_per_s
    pixel_hz = H_TOTAL * V_TOTAL * SCAN_HZ
    min_burst_cycles = 2 * BEATS_PER_BURST
    min_row_cycles = bursts_per_source_line * min_burst_cycles
    pause_s = Fraction(stall_cycles, USER_CLOCK_HZ)

    # Model one active HREF. Event n arrives at n + 1/2 pixel periods (n starts at 0).
    pixel_events_per_s = Fraction(capture_pclk_hz, BYTES_PER_PIXEL)
    active_arrivals = min(FRAME_WIDTH, ceil(pause_s * pixel_events_per_s - Fraction(1, 2)))

    def fifo_case(arrivals):
        demand = initial_fifo_events + arrivals
        return {
            "pixel_events_arriving_during_pause": arrivals,
            "entries_needed_if_all_accepted": demand,
            "exceeds_nominal_fifo_depth": demand > FIFO_DEPTH,
            "exceeds_depth_even_with_one_free_prefetch_entry": demand > FIFO_DEPTH + 1,
        }

    def row_window(width):
        # Row n's slot cannot accept n+2 until the scanner passes n's right edge.
        gap_pixels = 2 * H_TOTAL - width
        room_cycles = Fraction(gap_pixels * USER_CLOCK_HZ, pixel_hz)
        stalled_room = max(Fraction(0), room_cycles - stall_cycles)
        return {
            "release_to_line_head_pixels": gap_pixels,
            "ideal_release_to_line_head_s": Fraction(gap_pixels, pixel_hz),
            "available_user_cycles_pause_outside_window": room_cycles,
            "available_user_cycles_pause_at_slot_release": stalled_room,
            "deadline_impossible_even_without_other_overhead": stalled_room < min_row_cycles,
        }

    return {
        "scope": "ANALYTICAL_COUNTEREXAMPLE_ONLY_NOT_RTL_OR_HARDWARE",
        "assumptions": {
            "capture_width": FRAME_WIDTH, "capture_height": FRAME_HEIGHT,
            "capture_fps_per_camera": CAPTURE_FPS, "scan_hz": SCAN_HZ,
            "active_raster": [H_ACTIVE, V_ACTIVE], "total_raster": [H_TOTAL, V_TOTAL],
            "pixel_clock_hz": pixel_hz, "ddr_user_clock_hz": USER_CLOCK_HZ,
            "hypothetical_dvp_pclk_hz": capture_pclk_hz,
            "initial_fifo_entries_excluding_prefetch": initial_fifo_events,
            "fifo_depth_per_camera": FIFO_DEPTH, "stall_user_cycles_per_placement": stall_cycles,
            "stall_s": pause_s,
        },
        "average": {
            "bytes_per_frame": frame_bytes, "beats_per_frame": frame_bytes // BYTES_PER_BEAT,
            "bursts_per_frame": frame_bytes // burst_bytes, "bursts_per_source_line": bursts_per_source_line,
            "write_bursts_per_s": write_bursts_per_s, "read_bursts_per_s": read_bursts_per_s,
            "write_bytes_per_s": write_bursts_per_s * burst_bytes,
            "read_bytes_per_s": read_bursts_per_s * burst_bytes,
            "total_bursts_per_s": bursts_per_s, "total_bytes_per_s": bursts_per_s * burst_bytes,
            "min_data_cycles_per_burst": min_burst_cycles,
            "min_data_cycle_fraction_of_user_clock": Fraction(bursts_per_s * min_burst_cycles, USER_CLOCK_HZ),
        },
        "display": {
            "line_s": Fraction(H_TOTAL, pixel_hz),
            "vertical_blank_s": Fraction((V_TOTAL - V_ACTIVE) * H_TOTAL, pixel_hz),
            "horizontal_blank_user_cycles": Fraction((H_TOTAL - H_ACTIVE) * USER_CLOCK_HZ, pixel_hz),
            "min_data_cycles_per_source_row": min_row_cycles,
            "min_data_cycles_for_two_source_rows": 2 * min_row_cycles,
            "front": row_window(FRAME_WIDTH), "rear": row_window(FRAME_WIDTH // 2),
        },
        "fifo": {
            "pixel_events_per_s_while_href_active": pixel_events_per_s,
            "nominal_fill_s_continuous_href_no_pop": (FIFO_DEPTH - initial_fifo_events) / pixel_events_per_s,
            "pause_in_synthetic_idle_window": fifo_case(0),
            "pause_at_synthetic_href_start": fifo_case(active_arrivals),
        },
    }


def fraction_record(value):
    if isinstance(value, Fraction):
        return {"numerator": value.numerator, "denominator": value.denominator}
    raise TypeError(f"Cannot serialize {type(value).__name__}")


def write_json(path, data):
    with path.open("x", encoding="utf-8", newline="\n") as stream:
        json.dump(data, stream, default=fraction_record, indent=2, sort_keys=True)
        stream.write("\n")


def snapshot(project, name, result, argv):
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]*", name):
        raise ValueError("Run name must be a single alphanumeric, underscore or hyphen name")
    run = project / "build_runs" / name
    run.mkdir()
    records = {}
    for relative in SOURCES + EVIDENCE:
        data = (project / relative).read_bytes()
        records[relative] = {"bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}
        if relative in SOURCES:
            copy = run / "sources" / relative
            copy.parent.mkdir(parents=True, exist_ok=True)
            copy.write_bytes(data)

    write_json(run / "input_manifest.json", {
        "input_files_relative_to_project": records, "python": sys.version,
        "command_from_project": [sys.executable, "-B", SOURCES[0], *argv],
        "test_command_from_sources": TEST_COMMAND,
    })
    with (run / "unittest.log").open("xb") as log:
        tests = subprocess.run(TEST_COMMAND, cwd=run / "sources", stdout=log,
                               stderr=subprocess.STDOUT, check=False)
    result["targeted_unit_tests_exit_code"] = tests.returncode
    write_json(run / "result.json", result)
    return run, tests.returncode


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run-name", required=True)
    parser.add_argument("--capture-pclk-hz", type=int, default=84_000_000)
    parser.add_argument("--initial-fifo-events", type=int, default=0)
    parser.add_argument("--stall-cycles", type=int, default=2_500)
    args = parser.parse_args()
    project = Path(__file__).resolve().parents[1]
    try:
        result = budget(args.capture_pclk_hz, args.initial_fifo_events, args.stall_cycles)
        run, exit_code = snapshot(project, args.run_name, result, sys.argv[1:])
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(f"Analytical budget and counterexample: {run / 'result.json'}")
    return bool(exit_code)


if __name__ == "__main__":
    sys.exit(main())
