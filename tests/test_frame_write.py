"""Check the isolated DDR writer and arbiter targets and their RTL test inputs."""
import json
from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1]


class FrameWriteTests(unittest.TestCase):
    def test_internal_targets_do_not_enter_board_build(self):
        board = json.loads((ROOT / "project/project.json").read_text())
        build = (ROOT / "scripts/build.ps1").read_text()
        top = (ROOT / "rtl/board/dual_camera_top.v").read_text()
        for suite, path, module in (("FrameWrite", "frame_write", "frame_burst_writer"),
                                    ("DdrArbiter", "ddr_arbiter", "ddr_burst_arbiter")):
            config_path = f"project/{path}.json"
            config = json.loads((ROOT / config_path).read_text())
            with self.subTest(suite=suite):
                self.assertEqual(config["top"], module)
                self.assertEqual(config["part"], board["part"])
                self.assertEqual(config["constraints"], [])
                self.assertEqual(config["sources"], [f"rtl/memory/{module}.v"])
                self.assertFalse(set(config["sources"]) & set(board["sources"]))
                self.assertNotIn(module, top)
                self.assertIn(f"'{suite}' {{ '{config_path}' }}", build)
                self.assertIn(f"$Target -eq '{suite}' -and $Stage -eq 'Map'", build)

    def test_port_behavior_suites_use_real_client_and_transport(self):
        setup = (ROOT / "scripts/setup_modelsim.ps1").read_text()
        compile_do = (ROOT / "sim/modelsim_compile.do").read_text()
        for suite, module, marker in (
                ("FrameWrite", "frame_burst_writer", "writer_full_720p_transfer"),
                ("DdrArbiter", "ddr_burst_arbiter", "arbiter_dual_write_and_read")):
            with self.subTest(suite=suite):
                self.assertIn(f"'{suite}' {{ '{module}_tb' }}", setup)
                self.assertIn(f"PASS {marker}", setup)
                body = compile_do.split(f'elseif {{$simulation_suite eq "{suite}"}} {{', 1)[1]
                body = body.split("} elseif", 1)[0].split("} else", 1)[0]
                for source in {module, "frame_burst_writer", "ddr_native_burst"}:
                    self.assertIn(f"rtl memory {source}.v", body)
                self.assertIn(f"testbench {module}_tb.v", body)
                self.assertNotIn("vendor", body)
