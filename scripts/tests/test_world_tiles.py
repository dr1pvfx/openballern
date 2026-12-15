import concurrent.futures
from contextlib import closing
import importlib.util
import json
from pathlib import Path
import sqlite3
import tempfile
import threading
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zlib

from scripts.world_tiles import build, geometry, export, prepare, queue, ride
from scripts.world_tiles.__main__ import keys, selected


def result(job):
    return zlib.compress(
        build.encode(
            dict(
                tile=dict(
                    x=job["x"],
                    y=job["y"],
                    style="game",
                    version=1,
                    heights=[4] * 4225,
                    objects=[dict(kind="tree", points=[[0, 0]])],
                    credit="Fixture",
                ),
                details={},
            )
        )
    )


class WorldTiles(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.db = self.root / "world.db"
        self.claim = dict(worker="north", snapshot="v1")

    def test_ride_export_incremental_private_and_atomic(self):
        folder = self.root / "Atlas"
        queue.seed(self.db, "v1", [(5, 6), (7, 8)])
        job = queue.dispatch(self.db, "claim", self.claim)
        data = json.loads(zlib.decompress(result(job)))
        data["details"] = dict(look=["brick"] * 4, trees=[[0.4, 0.6, 8, 4]],
                               ways=[["steps", 2, [[0, 0], [1, 1]], "both"]],
                               points=[["street_lamp", 0.1, 0.5]], private="omit")
        raw = zlib.compress(build.encode(data))
        queue.dispatch(self.db, "finish", job, raw)
        with self.assertRaisesRegex(ValueError, "attribution"):
            ride.install(self.db, folder)
        credit = self.root / "credits"
        credit.write_text("Survey\nCC BY")
        self.assertEqual(ride.install(self.db, folder, credit), (1, 0))
        file = next(folder.glob("*/*.atlas"))
        first = file.read_bytes()
        tile = json.loads(geometry.expand(zlib.decompress(first, -15), 8 << 20))
        self.assertEqual(tile["look"], ["brick"] * 4)
        self.assertEqual(tile["trees"], [[0.4, 0.6, 8, 4]])
        self.assertEqual(tile["ways"], [["footway", 2, [[0, 0], [1, 1]]]])
        self.assertEqual(tile["lamps"], [[0.1, 0.5]])
        self.assertIn("Survey CC BY", tile["credits"])
        self.assertNotIn("private", tile)
        job = queue.dispatch(self.db, "claim", self.claim)
        queue.dispatch(self.db, "finish", job, result(job))
        self.assertEqual(ride.install(self.db, folder, credit), (1, 1))
        with closing(sqlite3.connect(self.db)) as db, db:
            db.execute("UPDATE results SET data=?", (b"broken",))
        with self.assertRaises(zlib.error):
            ride.install(self.db, folder, credit, replace=True)
        self.assertEqual(file.read_bytes(), first)

    def test_leases_survive_restart_and_late_results_never_replace_winner(self):
        self.assertEqual(queue.seed(self.db, "v1", [(5, 6), (5, 6)]), 1)
        with self.assertRaises(ValueError):
            queue.seed(self.db, "v2", [(4, 8)])
        with patch.object(queue.time, "time", return_value=100):
            first = queue.dispatch(self.db, "claim", self.claim)
            self.assertEqual(queue.dispatch(self.db, "claim", self.claim), {"wait": True})
        with patch.object(queue.time, "time", return_value=100 + queue.LEASE):
            self.assertFalse(queue.dispatch(self.db, "finish", first, result(first))["accepted"])
            second = queue.dispatch(self.db, "claim", self.claim)
            self.assertNotEqual(first["lease"], second["lease"])
            self.assertFalse(queue.dispatch(self.db, "finish", first, result(first))["accepted"])
            self.assertTrue(queue.dispatch(self.db, "finish", second, result(second))["accepted"])
            self.assertFalse(queue.dispatch(self.db, "finish", second, result(second))["accepted"])
        self.assertEqual(queue.seed(self.db, "v1", [(5, 6)]), 0)
        self.assertEqual(queue.dispatch(self.db, "claim", self.claim), {"wait": False})

    def test_bounded_retries_and_backoff(self):
        queue.seed(self.db, "v1", [(3, 5)])
        for i in range(queue.ATTEMPTS):
            with patch.object(queue.time, "time", return_value=100 * (i + 1)):
                job = queue.dispatch(self.db, "claim", self.claim)
                self.assertIn("lease", job)
                queue.dispatch(self.db, "fail", dict(job, error="BadData"))
                waiting = queue.dispatch(self.db, "claim", self.claim)
                self.assertEqual(waiting, dict(wait=i + 1 < queue.ATTEMPTS))

    def test_concurrent_http_claims_and_compressed_commit(self):
        token = "z" * 40
        queue.seed(self.db, "v1", [(4, 7), (4, 8)])
        httpd = queue.server(self.db, token, 0)
        self.addCleanup(httpd.server_close)
        thread = threading.Thread(target=httpd.serve_forever, args=(0.01,))
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(httpd.shutdown)
        port = httpd.server_port
        with self.assertRaisesRegex(ValueError, "403"):
            queue.request(port, "no", "claim", self.claim)
        with self.assertRaisesRegex(ValueError, "400"):
            queue.request(port, token, "claim", dict(self.claim, snapshot="v2"))

        def take(worker):
            return queue.request(port, token, "claim", dict(self.claim, worker=worker))

        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            jobs = list(pool.map(take, ["north", "south"]))
        self.assertEqual({j["y"] for j in jobs}, {7, 8})
        with self.assertRaisesRegex(ValueError, "400"):
            queue.request(port, token, "finish", jobs[0], result(jobs[1]))
        for job in jobs:
            self.assertTrue(queue.request(port, token, "finish", job, result(job))["accepted"])
        with closing(sqlite3.connect(self.db)) as db:
            self.assertEqual(len(list(selected(db, None))), 2)

    def test_mbtiles_tms_row_and_graphics_fallback(self):
        src = self.root / "region.mbtiles"
        with closing(sqlite3.connect(src)) as db, db:
            db.execute("CREATE TABLE tiles(zoom_level,tile_column,tile_row,tile_data)")
            db.executemany("INSERT INTO tiles VALUES(?,?,?,?)", [(14, 10, 0, b"a"), (12, 5, 7, b"b")])
        self.assertEqual(list(keys(SimpleNamespace(mbtiles=src))), [(10, 16383)])
        self.assertEqual(prepare.road({"highway": "residential", "width": "4.25 m"}), ("residential", 4.25))
        self.assertIsNone(prepare.road({"highway": "primary", "tunnel": "yes"}))
        self.assertEqual(prepare.project(0, 0), (8192, 8192))
        with self.assertRaises(ValueError):
            build.inflate(zlib.compress(b"a" * 100), 50)

    def test_premade_to_game_and_offline_view(self):
        args = SimpleNamespace(
            source=Path(__file__).parents[2] / "Resources/RSVE/Maps",
            mbtiles=None,
            details=None,
            images=None,
            credit="Fixture",
        )
        rec = build.build(args, 8647, 5292)
        data = zlib.compress(build.encode(rec))
        self.assertEqual(queue.valid_result(data, 8647, 5292)["style"], "game")
        rows = [(8647, 5292, data)]
        bundle = self.root / "bundle.js"
        bundle.write_text("void 0")
        folder = self.root / "node_modules/three"
        folder.mkdir(parents=True)
        (folder / "LICENSE").write_text("License")
        out = self.root / "view.html"
        export.viewer(rows, out, bundle, "</script><script>bad")
        self.assertNotIn("</script><script>bad", out.read_text())
        with self.assertRaises(ValueError):
            export.viewer(rows, out, bundle, "map", [0, 0])

    @unittest.skipUnless(
        all(importlib.util.find_spec(m) for m in ("shapely", "PIL", "scipy", "mapbox_vector_tile")),
        "Install optional map tools",
    )
    def test_vector_to_geometry_and_model_guard(self):
        import mapbox_vector_tile
        from PIL import Image

        feature = dict(
            geometry="POLYGON ((100 100, 100 900, 900 900, 900 100, 100 100))",
            properties={"render_height": 9},
        )
        pbf = mapbox_vector_tile.encode(dict(name="building", features=[feature]))
        (self.root / "5-6.pbf").write_bytes(pbf)
        Image.new("RGB", (256, 256), (128, 12, 0)).save(self.root / "1-1.png")
        image = Image.new("RGB", (256, 256), (165, 100, 80))
        image.save(self.root / "5-6.jpg")
        args = SimpleNamespace(
            source=self.root,
            images=self.root,
            mbtiles=None,
            details=None,
            credit="Fixture",
            model="vision",
            ollama_host="localhost",
            ollama_port=11434,
        )
        with patch.object(build.http.client, "HTTPConnection") as conn:
            response = conn.return_value.getresponse.return_value
            response.status = 200
            response.read.return_value = build.encode(dict(message=dict(content='{"NW":"unknown"}')))
            with self.assertRaises(ValueError):
                build.build(args, 5, 6)
            content = json.dumps(dict.fromkeys(build.QUADS, "brick"))
            response.read.return_value = build.encode(dict(message=dict(content=content)))
            record = build.build(args, 5, 6)
            self.assertEqual(record["tile"]["heights"], [12] * 4225)
            self.assertEqual(record["tile"]["objects"][0]["height"], 9)
            self.assertEqual(record["details"]["look"], ["brick"] * 4)
            self.assertIn("color", record["tile"]["objects"][0])
