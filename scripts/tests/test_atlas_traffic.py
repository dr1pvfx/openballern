import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts.world_tiles import heat, traffic


class TrafficTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.data = self.root / "count.geojson"
        self.line = [[0.001, 0], [0.002, 0]]
        self.feature = dict(type="Feature", id=1, properties={"count": 100},
                            geometry=dict(type="LineString", coordinates=self.line))

    def write(self, *features):
        self.data.write_text(json.dumps(dict(type="FeatureCollection", features=features)))

    def test_projected_length_and_segmentation(self):
        self.write(self.feature)
        scores, n = traffic.read(self.data, "count")
        self.assertEqual(n, 1)
        self.assertAlmostEqual(scores[8192, 8192], 11.13195, places=4)
        self.line.insert(1, [0.0015, 0])
        self.write(self.feature)
        self.assertAlmostEqual(traffic.read(self.data, "count")[0][8192, 8192], scores[8192, 8192])

    def test_clips_boundaries_reverse_and_wrap(self):
        a = (16383.5, 8192)
        b = (0.5, 8192)
        scores = dict(traffic.split_edge(a, b))
        self.assertEqual(scores, dict(traffic.split_edge(b, a)))
        self.assertEqual(set(scores), {(16383, 8192), (0, 8192)})
        self.assertAlmostEqual(sum(scores.values()), 40075.016686 / 16384)
        self.assertEqual(list(traffic.split_edge(a, a)), [])
        self.assertEqual([k for k, _ in traffic.split_edge((2, 2), (5, 5))], [(2, 2), (3, 3), (4, 4)])

    def test_no_bridge_between_multiline_parts(self):
        self.feature["geometry"] = dict(type="MultiLineString", coordinates=[
            self.line, [[5.01, 51], [5.011, 51]]])
        self.write(self.feature)
        self.assertEqual(len(traffic.read(self.data, "count")[0]), 2)

    def test_reject_bad_counts_geometry_and_duplicates(self):
        self.write(self.feature, self.feature)
        with self.assertRaises(ValueError):
            traffic.read(self.data, "count")
        for count in (True, -3, 1.5, None):
            self.write(dict(self.feature, properties={"count": count}))
            with self.assertRaises(ValueError):
                traffic.read(self.data, "count")
        self.line.append([500000, 5900000])
        self.write(self.feature)
        with self.assertRaises(ValueError):
            traffic.read(self.data, "count")

    def test_separate_queue_never_repeats_installed_or_pinned_work(self):
        self.write(self.feature)
        out = self.root / "pass"
        pins = self.root / "pins.json"
        pins.write_text("[[8192,8192],[1,1]]")
        credits = self.root / "credits.txt"
        credits.write_text("Test city, annual counts")
        atlas = self.root / "atlas"
        (atlas / "8193").mkdir(parents=True)
        (atlas / "8193/8192.atlas").write_bytes(b"abc")
        args = ["heat", "--traffic", str(self.data), "--credits", str(credits), "--field", "count",
                "--budget-mib", "1", "--reserve-kib", "100", "--atlas", str(atlas),
                "--pin", str(pins), "--out", str(out)]
        with patch("sys.argv", args), patch("builtins.print"):
            heat.main()
        report = json.loads((out / "report.json").read_bytes())
        self.assertNotIn("total_visits", report)
        self.assertEqual(report["covered_rider_km"], 11.132)
        self.assertEqual(report["pinned_rider_km"], 0)
        self.assertEqual(report["credits"], credits.read_text())
        self.assertEqual(report["additional_tiles"], 8)
        self.assertEqual(report["active_tiles"], 10)
        extra = set(heat.BASE["tile_list"](out / "additional.json"))
        self.assertEqual(extra, heat.neighborhood(8192, 8192) - {(8192, 8192), (8193, 8192)})
