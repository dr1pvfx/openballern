import json
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import MagicMock


builder = runpy.run_path(str(Path(__file__).parents[1] / "map-tiles.py"))


class MapTilesTests(unittest.TestCase):
    def test_explicit_download_stops_before_budget_and_bounds_unknown_lengths(self):
        session = MagicMock()
        response = session.get.return_value.__enter__.return_value
        response.status_code = 200
        response.headers = {}
        response.iter_content.return_value = [b"a", b"b"]
        budget = builder["DownloadBudget"]()
        budget.available = 3
        self.assertEqual(budget.get(session, "tile", 2), b"ab")
        self.assertEqual(budget.remaining, 2999)
        with self.assertRaises(SystemExit):
            budget.get(session, "tile", 2)
        budget.remaining = 0
        with self.assertRaises(SystemExit):
            budget.get(session, "tile", 1)
        self.assertEqual(session.get.call_count, 1)
        with self.assertRaises(ValueError):
            builder["DownloadBudget"]().get(session, "tile", 1)

    def test_kit_input_is_only_valid_tile_numbers(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, "tiles.json")
            for value in ([], {}, [[False, 1]], [[-1, 0]], [[0, 16384]], [[0.5, 1]], [[0, 1, 2]]):
                path.write_text(json.dumps(value))
                with self.assertRaises(ValueError):
                    builder["tile_list"](path)
            path.write_text("[[0,16383],[0,16383],[2,3]]")
            self.assertEqual(builder["tile_list"](path), [(0, 16383), (2, 3)])

    def regions(self, points):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, "test.gpx")
            track = "".join(f'<trkpt lat="{lat}" lon="{lon}"/>' for lat, lon in points)
            path.write_text(f'<gpx xmlns="urn:example"><trk><trkseg>{track}</trkseg></trk></gpx>')
            return builder["regions"]([path])

    def test_intermediate_tiles_and_wrapping(self):
        points = [(53.558, 10), (53.62, 10)]
        tiles = self.regions(points)
        self.assertIn((8647, 5292), tiles)
        self.assertEqual(self.regions(points[::-1]), tiles)
        self.assertEqual({x for x, y in self.regions([(0, 179.999), (0, -179.999)])}, {0, 16383})

    def test_dem_uses_neighbor_pixels_for_shared_edges(self):
        self.assertEqual(builder["terrain_keys"](0, 0), {(4095, 0), (0, 0)})
        self.assertEqual(builder["terrain_keys"](5, 6), {(1, 1)})
        self.assertEqual(builder["terrain_keys"](4, 4), {(0, 0), (0, 1), (1, 0), (1, 1)})

    def test_only_mapped_features(self):
        kind = builder["category"]
        self.assertEqual(kind("transportation", {"class": "cycleway"}), "cycleway")
        self.assertIsNone(kind("transportation", {"class": "minor", "brunnel": "tunnel"}))
        self.assertIsNone(kind("poi", {"class": "shop", "name": "unrelated"}))
        self.assertEqual(kind("landcover", {"class": "wood"}), "forest")
