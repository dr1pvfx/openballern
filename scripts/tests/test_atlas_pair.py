from contextlib import closing
import gzip
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from scripts.world_tiles import mac, pair, routes, spiral


class PairTests(unittest.TestCase):
    def test_inverse_at_edges_poles_and_wrap(self):
        for size in range(2, 15):
            for origin in [(0, 0), (size - 1, size // 2), (1, size - 1)]:
                index = 0
                while cell := spiral.next_cell(origin, index, size):
                    self.assertEqual(pair.index_of(origin, cell[1:], size), cell[0])
                    index = cell[0] + 1

    def test_pairing_after_partial_spiral_and_restart(self):
        origin = (0, 1)
        seq = []
        i = 0
        while len(seq) < 500:
            cell = spiral.next_cell(origin, i)
            seq.append(cell)
            i = cell[0] + 1
        with closing(sqlite3.connect(":memory:")) as host, closing(sqlite3.connect(":memory:")) as helper:
            spiral.init(host, origin)
            for cell in seq[:24]:
                spiral.save(host, cell, b"old", True)
            start = seq[23][0] + 1
            plan = pair.assignment(origin, start, [seq[j][1:] for j in (3, 54, 80, 54, 25)])
            digest = pair.configure(host, plan, False)
            self.assertEqual(pair.configure(helper, plan, True), digest)
            self.assertEqual(len(plan["priority"]), 3)
            for db in (host, helper):
                for i in range(500):
                    cursor = db.execute("SELECT cursor FROM progress").fetchone()[0]
                    cell = pair.next_job(db, origin, cursor)
                    if db is helper and i < 3:
                        self.assertEqual(cell, (None, *plan["priority"][i]))
                        self.assertEqual(cursor, start)
                    if cell[0] is not None and cell[0] > seq[-1][0]:
                        break
                    spiral.save(db, cell, b"new", True)
                    if i == 2:
                        self.assertEqual(pair.configure(db, plan, db is helper), digest)
            a, b = [set(db.execute("SELECT x,y FROM results")) for db in (host, helper)]
            self.assertFalse(a & b)
            self.assertEqual(a | b, {cell[1:] for cell in seq})
            self.assertTrue(set(map(tuple, plan["priority"])) <= b)
            with self.assertRaises(ValueError):
                pair.configure(host, plan, True)
            with self.assertRaises(ValueError):
                pair.configure(helper, dict(plan, priority=[]), True)

    def test_battery_prevents_download_and_failed_cell_retries(self):
        with closing(sqlite3.connect(":memory:")) as db, patch.object(mac, "blocked") as blocked, patch.object(
            mac.planet, "scene", side_effect=TimeoutError
        ) as scene:
            pair.configure(db, pair.assignment((5, 6), 0, [(3, 4)]), True)
            blocked.return_value = "Battery"
            mac.tick(db)
            scene.assert_not_called()
            blocked.return_value = None
            with self.assertRaises(TimeoutError):
                mac.tick(db)
            self.assertEqual(pair.next_job(db, (5, 6), 0), (None, 3, 4))
            self.assertEqual(db.execute("SELECT count(*) FROM results").fetchone()[0], 0)

    def test_archive_ignores_virtual_and_unrelated_and_deduplicates(self):
        try:
            import defusedxml
        except ImportError:
            self.skipTest("Install the route reader dependencies")
        gpx = b'<gpx><trk><trkseg><trkpt lat="53" lon="10"/></trkseg></trk></gpx>'
        tcx = b'<Track><Position><LatitudeDegrees>53</LatitudeDegrees><LongitudeDegrees>10</LongitudeDegrees></Position></Track>'
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "export.zip"
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("activities.csv", "Filename,Activity Type\nactivities/indoor.fit.gz,Virtual Ride\n")
                archive.writestr("activities/indoor.fit.gz", b"skip")
                archive.writestr("activities/a.tcx.gz", gzip.compress(tcx))
                archive.writestr("routes/b.gpx", gpx)
                archive.writestr("photos/unrelated.gpx", b"skip")
            cells, stats = routes.read([path])
            self.assertEqual(set(cells), routes.coverage([(10, 53)]))
            self.assertEqual(stats, dict(cells=len(cells), tracks=2, virtual=1))

    def test_no_intercontinental_fill(self):
        self.assertLessEqual(len(routes.coverage([(1, 15), (-123, 51)])), 8)
        self.assertLessEqual(len(routes.coverage([(179.999, 51), (-179.999, 51)])), 8)

    def test_bad_route_goes_to_back_and_role_is_enforced(self):
        with closing(sqlite3.connect(":memory:")) as db, patch.object(
            mac, "blocked", return_value=None
        ), patch.object(mac, "prepare", side_effect=ValueError):
            pair.configure(db, pair.assignment((5, 6), 0, [(3, 4), (7, 8)]), True)
            with self.assertRaises(ValueError):
                spiral.supervise(db, (5, 6))
            with self.assertRaises(ValueError):
                mac.tick(db)
            self.assertEqual(pair.next_job(db, (5, 6), 0), (None, 7, 8))
            self.assertEqual(db.execute("SELECT COUNT(*) FROM reserved").fetchone()[0], 2)
            spiral.save(db, (None, 7, 8), b"", False)
            self.assertEqual(pair.next_job(db, (5, 6), 0), (None, 3, 4))

    def test_interrupted_game_install_recovers_without_rebuilding(self):
        with tempfile.TemporaryDirectory() as tmp, closing(sqlite3.connect(":memory:")) as db, patch.object(
            mac, "blocked", return_value=None
        ), patch.object(mac, "GAME", Path(tmp)), patch.object(mac.planet, "scene") as scene:
            pair.configure(db, pair.assignment((5, 6), 0, [(3, 4)]), True)
            scene.return_value = dict(
                tile=dict(x=3, y=4, version=1, style="game", heights=[0]*4225, credit="test", objects=[]),
                details={},
            )
            with patch.object(mac.ride, "write_cell", side_effect=OSError):
                with self.assertRaises(OSError):
                    mac.tick(db)
            with patch.object(pair, "next_job", return_value=None):
                mac.tick(db)
            self.assertTrue((Path(tmp) / "3/4.atlas").is_file())
            scene.assert_called_once()
            self.assertEqual(db.execute("SELECT cursor,total FROM progress").fetchone(), (0, 1))
