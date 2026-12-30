"""Check the extended DDR diagnostic's two x16 model traces, not hardware timing."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil


RUNS = Path(__file__).resolve().parents[1] / "build_runs"
BASE = RUNS / "ddr_diag_extended_phy_full_r1"
TRIAL = RUNS / "ddr_diag_extended_local_reset_phy_replay_r1" / "snapshot"
CAL = "# DDR_DIAG_PHY_CAL ps=2512830000.0 ps"
DATA = re.compile(
    r"# ddr_diagnostic_phy_tb\.memories\[([01])\]\.memory\.data_task: at time "
    r"(\d+)\.0 ps INFO: (WRITE|READ) @ DQS= bank = ([0-7]) row = ([\da-f]+) "
    r"col = ([\da-f]+) data = ([\da-f]{4})"
)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def records(path):
    calibrated = False
    with path.open(encoding="utf-8", errors="replace") as log:
        for number, line in enumerate(log, 1):
            if line.strip() == CAL:
                require(not calibrated, "duplicate calibration")
                calibrated = True
            if calibrated and "@ DQS=" in line:
                m = DATA.fullmatch(line.rstrip())
                require(m, f"{path}:{number}: unrecognized DQS record")
                chip, time, op, bank, row, col, data = m.groups()
                yield int(chip), int(time), op, int(bank), int(row, 16), int(col, 16), int(data, 16)
    require(calibrated, "missing calibration")


def inspect(trace):
    # One native burst = 16 x 256 bits = 128 columns from each x16 chip.
    # The extended probe fills eight blocks, then reads those same eight.
    blocks = []
    gaps = []
    writes = reads = 0
    for index, (chip, time, op, bank, row, col, data) in enumerate(trace):
        burst, offset = divmod(index, 256)
        slot = burst % 8
        key = bank, row, col - offset // 2
        if burst < 8 and not offset:
            require(key not in blocks and key[2] % 128 == 0, f"aliased block {burst}")
            blocks.append(key)
        require(key == blocks[slot] and chip == offset % 2, f"address/chip order at {index}")
        require(index == 0 or time > trace[index-1][1], f"time order at {index}")
        require(op == ("READ" if burst % 16 >= 8 else "WRITE"), f"direction at {index}")
        if op == "READ":
            # Masked WRITE records contain the memory model's merged data.
            previous = trace[index - 8*256]
            require(previous[3:] == (bank, row, col, data), f"write/read difference at {index}")
            if offset == 255:
                reads += 1
                gaps.append(trace[index-255][1] - trace[index-8*256][1])
        elif offset == 255:
            writes += 1
    require(len(blocks) == 8 and gaps and min(gaps) > 0, "no complete write/read sequence")
    return dict(records=len(trace), complete_write_blocks=writes, complete_read_blocks=reads,
                partial_block_records=len(trace) % 256, pin_bank_row_col=blocks,
                last_write_to_first_same_block_read_ps=[min(gaps), max(gaps)])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("run_name")
    name = parser.parse_args().run_name
    require(re.fullmatch(r"[a-zA-Z0-9_]+", name), "bad run name")
    dest = RUNS / name
    dest.mkdir()
    manifest = {}
    for label, source in (("control", BASE), ("trial", TRIAL)):
        for file in ("simulation.log", "input_manifest.json", "result.json"):
            original = source / file
            snapshot = dest / (label + "_" + file)
            shutil.copyfile(original, snapshot)
            digest = hashlib.sha256(original.read_bytes()).hexdigest()
            require(hashlib.sha256(snapshot.read_bytes()).hexdigest() == digest, "snapshot mismatch")
            manifest[snapshot.name] = dict(source=str(original), sha256=digest)
    script = Path(__file__)
    shutil.copyfile(script, dest / script.name)
    manifest[script.name] = dict(source=str(script), sha256=hashlib.sha256(script.read_bytes()).hexdigest())
    (dest / "inputs.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    control = list(records(dest / "control_simulation.log"))
    trial = list(records(dest / "trial_simulation.log"))
    require(len(control) == 320*256 and 0 < len(trial) < len(control), "unexpected run lengths")
    require(control[:len(trial)] == trial, "trial differs from control before truncation")
    report = dict(control=inspect(control), trial=inspect(trial), identical_trial_prefix=True,
                  trial_full_simulation="NOT_COMPLETED", hardware_fence="NOT_PROVEN",
                  scope="Post-calibration x16 model data events only. Intervals include intervening traffic.")
    text = json.dumps(report, indent=2)
    (dest / "trace_audit.json").write_text(text, encoding="utf-8")
    print(text)


if __name__ == "__main__":
    main()
