from contextlib import closing
import json
import sqlite3
from pathlib import Path
import tempfile
import unittest
import zlib

from scripts.world_tiles import build, demand, geometry, queue, routes, spiral


class GeometryTests(unittest.TestCase):
    def test_native_fixture_and_bounds(self):
        # Also decoded by AtlasStorageTests in Swift.
        data = b"[[0.25,1],[0.2,0],[1,-10,300],[0.5,0.5,1.2,4.5],[0.000122,0.999878,2,3]]"
        fixture = bytes([65,84,71,50,11,0,0,0,91,5,44,2,44,3,44,6,44,7,93,128,32,128,128,1,
                         128,146,244,1,0,2,19,216,4,128,32,128,32,24,90,2,254,127,40,60])
        self.assertEqual(geometry.compact(data), fixture)
        self.assertEqual(geometry.expand(fixture, 512), data)
        for size in range(4, len(fixture)):
            with self.assertRaises(ValueError):
                geometry.expand(fixture[:size], 512)
        with self.assertRaises(ValueError):
            geometry.expand(fixture, 50)
        with self.assertRaises(ValueError):
            geometry.expand(fixture + b"x", 512)

    def test_full_precision_fallback_and_legacy(self):
        sample = dict(heights=[i * 3 % 67 - 0.25 for i in range(4225)],
                      trees=[[0.333333333333, 0.5, 10.1, 1.1], [1e-8, 0.3, 5, 2]],
                      text='☃ [12,34] "heights":[3,4] \\',
                      paths=[[0.3333333, 0.25], [0.25, 0.2499999], [0.5, 0.4]],
                      faces=[[101000, 26391, -5], [1001, -13000, 911]])
        raw = build.encode(sample)
        for data in [geometry.compress(raw), zlib.compress(raw), geometry.compress(raw, legacy=True)]:
            self.assertEqual(json.loads(geometry.scene(data)), sample)
        self.assertEqual(geometry.scene(zlib.compress(raw)), raw)
        with self.assertRaises(ValueError):
            geometry.scene(geometry.compress(raw) + b"trailing")

    def test_grid_codec_saves_space_and_keeps_detail(self):
        points = [[n/10_000_000, n/10_000_000] for n in geometry.ROAD]
        raw = build.encode(points)
        data = geometry.compress(raw)
        self.assertLess(len(data), len(zlib.compress(raw)))
        self.assertEqual(json.loads(geometry.scene(data)), points)

    def test_priority_seed_preserves_leases_and_precedes_ordinary_jobs(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp)/"pass.db"
            data = Path(temp)/"demand.json"
            claim = dict(snapshot="new", worker="helper")
            queue.seed(path, "new", [(0, 0), (1, 1), (2, 2)])
            lease = queue.dispatch(path, "claim", claim)
            rows = [dict(x=x, y=x, visits=n, pending=n) for x, n in [(0, 50), (2, 5), (3, 9), (3, 1)]]
            data.write_text(json.dumps(rows))
            self.assertEqual(queue.seed_demand(path, "new", data), 2)
            self.assertEqual(queue.seed_demand(path, "new", data), 0)
            self.assertEqual([queue.dispatch(path, "claim", claim)["x"] for _ in range(3)], [3, 2, 1])
            self.assertTrue(queue.dispatch(path, "fail", dict(lease,error="test"))["accepted"])
            self.assertEqual(queue.seed_demand(path, "new", data), 0)
            data.write_text(json.dumps([dict(rows[0], pending=-1)]))
            with self.assertRaises(ValueError):
                queue.seed_demand(path, "new", data)

    def test_local_demand_counts_each_track_once_without_margin(self):
        try:
            import defusedxml
        except ImportError:
            self.skipTest("Install route reader dependencies")
        with tempfile.TemporaryDirectory() as folder:
            gpx = Path(folder)/"one.gpx"
            gpx.write_bytes(b'<gpx><trk><trkseg>' + b'<trkpt lat="0" lon="0.001"/>' * 9 + b'</trkseg></trk></gpx>')
            items, _ = routes.read([gpx, gpx], demand=True)
            self.assertEqual(items, [dict(x=8192, y=8192, visits=2, pending=2)])

    def test_dashboard_and_queue_cannot_modify_a_spiral(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            path = root / "spiral.db"
            with closing(sqlite3.connect(path)) as db:
                spiral.init(db, (4, 5))
            source = root / "interest.json"
            source.write_text('[{"x":4,"y":5,"pending":3,"visits":6}]')
            with self.assertRaisesRegex(ValueError, "separate"):
                queue.seed_demand(path, "pass", source)
            report = root / "report.html"
            demand.report(source, root, report)
            self.assertIn('"installed": false', report.read_text())
            self.assertNotIn("__TILES__", report.read_text())
            source.write_text('[{"x":4,"y":5,"pending":3,"visits":6,"name":"extra"}]')
            with self.assertRaises(ValueError):
                demand.report(source, root, root/"private.html")
