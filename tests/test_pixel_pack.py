"""Check that pixel staging stays out of the board build."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class PixelPackTests(unittest.TestCase):
    def test_target_and_board_boundary(self):
        target = json.loads((ROOT / "project/pixel_pack.json").read_text())
        board = json.loads((ROOT / "project/project.json").read_text())
        self.assertEqual(target["top"], "rgb565_beat_pack")
        self.assertEqual(target["part"], board["part"])
        self.assertEqual(target["constraints"], [])
        self.assertEqual(target["sources"], ["rtl/memory/rgb565_beat_pack.v"])
        self.assertFalse(set(target["sources"]) & set(board["sources"]))
        build = (ROOT / "scripts/build.ps1").read_text()
        self.assertIn("'PixelPack' { 'project/pixel_pack.json' }", build)
        self.assertIn("$Target -eq 'PixelPack' -and $Stage -eq 'Map'", build)

    def test_isolated_raster_simulation(self):
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        self.assertIn("'PixelPack' { 'rgb565_beat_pack_tb' }", setup)
        self.assertIn("PASS pack_full_720p", setup)
        body = (ROOT / "sim/modelsim_compile.do").read_text().split(
            'elseif {$simulation_suite eq "PixelPack"} {', 1)[1].split("} else", 1)[0]
        self.assertIn("rtl memory rgb565_beat_pack.v", body)
        self.assertIn("testbench rgb565_beat_pack_tb.v", body)
        self.assertNotIn("vendor", body)
