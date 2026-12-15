import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zlib

from . import coverage


class PublicIndexTests(unittest.TestCase):
    def test_only_complete_catalogued_cells(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / "Atlas/12"
            folder.mkdir(parents=True)
            objects = [
                dict(kind="road", points=[[0, 0], [0, 0.001], [1, 0.5]]),
                dict(kind="building", points=[])
            ]
            data = dict(version=1, tile=dict(x=12, y=8, heights=[0]*4225, objects=objects),
                        trees=[[], []], credits=["private"])
            (folder / "8.atlas").write_bytes(zlib.compress(json.dumps(data).encode())[2:-4])
            (folder / "9.atlas").write_bytes(b"private")
            routes = {name: ["Spain", "Climbs", "private"] for name in ("A", "B")}
            with patch("scripts.world_tiles.hotspots.course",
                       return_value=([(0, 0, 0, 123.6)], {(12, 8)})):
                index = coverage.previews(routes, root)
                self.assertEqual(index["tiles"], [[12, 8, 2, 1, "M0 0 64 32"]])
                self.assertEqual([r["metres"] for r in index["routes"]], [124, 124])
                self.assertNotIn("private", json.dumps(index))
                with self.assertRaises(ValueError):
                    coverage.previews({"../private": routes["A"]}, root)
                with self.assertRaises(ValueError):
                    coverage.read_cell(folder / "8.atlas", 12, 7)
                (folder / "8.atlas").unlink()
                with self.assertRaises(FileNotFoundError):
                    coverage.previews(routes, root)
