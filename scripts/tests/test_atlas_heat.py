import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts.world_tiles import heat, queue, routes


class HeatTests(unittest.TestCase):
    def test_exact_budget_overlap_pins_and_cold_visits(self):
        a, b, c, d, pin = [(x, 1) for x in range(5)]
        counts = {d: 2, c: 4, b: 4, a: 10}
        views = {a: {a, d}, b: {b, d}, c: {c, d}, d: {d}}
        active, deferred, report = heat.select(counts, views, {pin}, {a: 5}, 35, 10, 3)
        self.assertEqual(active, [a, b, d, pin])
        self.assertEqual(deferred, [c])
        self.assertEqual(report["planned_bytes"], 35)
        self.assertEqual(report["views_over_budget"], 1)
        self.assertEqual(report["covered_visits"], 16)
        with self.assertRaises(ValueError):
            heat.select(counts, views, {pin}, {}, 9, 10, 3)

    def test_large_view_skipped_as_unit_and_cold_tiles_can_return(self):
        a, b, c = [(x, 1) for x in range(3)]
        views = {a: {a, b}, c: {c}}
        for visits, expected in ((2, []), (3, [c])):
            active, _, report = heat.select({a: 10, c: visits}, views, set(), {}, 10, 10, 3)
            self.assertEqual(active, expected)
            self.assertEqual(report["covered_visits"], visits if expected else 0)

    def test_ready_excludes_partial_views_and_incomplete_pin_set(self):
        a, b, c, d = [(x, 1) for x in range(4)]
        ready, visits = heat.available([a, b, c, d], {a: 9, b: 3}, {a: {a, c}, b: {b, d}},
                                       {a, c}, {a: 1, b: 2, d: 3})
        self.assertEqual(ready, [b, d])
        self.assertEqual(visits, 3)

    def test_footprints_per_center_and_wrap(self):
        points = [(179.999, 51), (-179.999, 51), None, (1, 53)]
        views = {}
        centers = routes.coverage(points, footprints=views)
        self.assertEqual(centers, routes.coverage(points, 0))
        self.assertEqual(set(views), centers)
        self.assertEqual(set.union(*views.values()), routes.coverage(points))
        for (x, y), view in views.items():
            self.assertIn((x, y), view)
            self.assertLessEqual(view, heat.neighborhood(x, y))
            if x == 0:
                self.assertIn((16383, y), view)
        self.assertIn((0, 3), heat.neighborhood(16383, 0))
        self.assertTrue(all(y >= 0 for x, y in heat.neighborhood(0, 0)))

    def test_disqualified_track_leaves_no_camera_tiles(self):
        def late_virtual(*args):
            yield 1, 53
            raise routes.VirtualRide()

        with tempfile.TemporaryDirectory() as tmp, patch.object(routes, "positions", late_virtual):
            path = Path(tmp) / "activity.fit"
            path.touch()
            views = {}
            rows, stats = routes.read([path], demand=True, footprints=views)
            self.assertEqual(stats["virtual"], 1)
            self.assertEqual((rows, views), ([], {}))

    def test_operator_pass_only_seeds_active_cells(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            out = root / "plan"
            demand = root / "visits.json"
            demand.write_text(json.dumps([dict(x=12, y=8000, visits=3, pending=3),
                                          dict(x=90, y=8000, visits=90, pending=1)]))
            atlas = root / "Atlas"
            (atlas / "12").mkdir(parents=True)
            (atlas / "12/8000.atlas").write_bytes(b"abc")
            args = ["heat", "--demand", str(demand), "--budget-mib", "1",
                    "--reserve-kib", "127", "--out", str(out), "--atlas", str(atlas)]
            with patch("sys.argv", args), patch("builtins.print"):
                heat.main()
                with self.assertRaises(FileExistsError):
                    heat.main()
            keys = heat.BASE["tile_list"](out / "active.json")
            self.assertEqual(set(keys), heat.neighborhood(12, 8000))
            report = json.loads((out / "report.json").read_bytes())
            self.assertEqual(report["planned_bytes"], 3 + 8 * 127 * 1024)
            self.assertEqual(report["covered_visits"], 3)
            self.assertEqual(report["ready_bytes"], 0)
            self.assertEqual(len(heat.BASE["tile_list"](out / "missing.json")), 8)
            self.assertEqual(queue.seed(root / "pass.db", "test", keys), 9)
            self.assertIn([90, 8000], json.loads((out / "deferred.json").read_bytes()))
