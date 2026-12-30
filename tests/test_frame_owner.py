"""Check isolation and matching public target registrations."""
import json
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]


class FrameOwnerTests(unittest.TestCase):
    def test_target_is_not_a_board_design(self):
        target = json.loads((ROOT / "project/frame_owner.json").read_text())
        board = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(target["top"], "frame_slot_owner")
        self.assertEqual(target["part"], board["part"])
        self.assertEqual(target["constraints"], [])
        self.assertEqual(target["sources"], ["rtl/memory/frame_slot_owner.v"])
        self.assertFalse(set(target["sources"]) & set(board["sources"]))
        self.assertNotIn("frame_slot_owner", (ROOT / "rtl/board/dual_camera_top.v").read_text())

    def test_build_and_sim_entries_match(self):
        build = (ROOT / "scripts/build.ps1").read_text()
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        build_targets = re.search(r"\[ValidateSet\(([^)]*)\)\]\[string\]\$Target", build)
        sim_suites = re.search(r"\[ValidateSet\(([^)]*)\)\]\[string\]\$Suite", setup)
        self.assertIsNotNone(build_targets)
        self.assertIsNotNone(sim_suites)
        build_only = {"CameraClockProbe", "CameraClockRegionProbe", "CameraClockIoProbe",
                      "CameraFrontClockProbe"}
        registered_build = set(re.findall(r"'(\w+)'", build_targets[1]))
        registered_sim = set(re.findall(r"'(\w+)'", sim_suites[1]))
        self.assertEqual(registered_build, registered_sim | build_only)
        self.assertFalse(registered_sim & build_only)
        self.assertIn("'FrameOwner' { 'project/frame_owner.json' }", build)
        self.assertIn("$Target -eq 'FrameOwner' -and $Stage -eq 'Map'", build)
        self.assertIn("'FrameOwner' { 'frame_slot_owner_tb' }", setup)
        self.assertIn("PASS frame_slot_owner_tb", setup)
        body = (ROOT / "sim/modelsim_compile.do").read_text().split(
            'elseif {$simulation_suite eq "FrameOwner"} {', 1)[1].split("} else", 1)[0]
        self.assertIn("rtl memory frame_slot_owner.v", body)
        self.assertIn("testbench frame_slot_owner_tb.v", body)
        self.assertNotIn("vendor", body)
