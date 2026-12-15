from contextlib import closing
import io
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch, Mock

from scripts.world_tiles import planet, spiral


class Atlas(unittest.TestCase):
    def test_rings_and_restart(self):
        coords = [spiral.next_cell((4, 4), i)[1:] for i in range(10)]
        self.assertEqual(
            coords, [(4, 4), (5, 4), (5, 5), (4, 5), (3, 5), (3, 4), (3, 3), (4, 3), (5, 3), (6, 3)]
        )

    def test_wrap_and_poles(self):
        for size in range(2, 14):
            for y in range(size):
                n, seen = 0, set()
                while cell := spiral.next_cell((0, y), n, size):
                    index, a, b = cell
                    self.assertNotIn((a, b), seen)
                    seen.add((a, b))
                    n = index + 1
                self.assertEqual(seen, {(x, z) for x in range(size) for z in range(size)})

    def test_progress_and_blob_commit_together(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "atlas.db"
            with closing(sqlite3.connect(path)) as db:
                spiral.init(db, (4, 4))
                spiral.save(db, (0, 4, 4), b"scene", True)
                with self.assertRaises(sqlite3.IntegrityError):
                    spiral.save(db, (7, 4, 4), b"replacement", True)
            with closing(sqlite3.connect(path)) as db:
                spiral.init(db, (4, 4))
                with self.assertRaises(ValueError):
                    spiral.init(db, (5, 5))
                self.assertEqual(db.execute("SELECT data FROM results").fetchone()[0], b"scene")
                row = spiral.status(db)
                self.assertEqual((row["cursor"], row["total"], row["classified"]), (1, 1, 1))

    def test_pause_survives_restart_and_no_worker_starts(self):
        with tempfile.TemporaryDirectory() as tmp, closing(sqlite3.connect(":memory:")) as db, patch.object(
            spiral, "PAUSE", Path(tmp) / "flag"
        ), patch.object(spiral, "unload") as unload, patch.object(
            spiral.mp, "Process"
        ) as worker, patch.object(
            spiral.time, "sleep", side_effect=KeyboardInterrupt
        ):
            spiral.init(db, (4, 4))
            spiral.control("pause")
            for _ in range(2):
                with self.assertRaises(KeyboardInterrupt):
                    spiral.supervise(db, (4, 4))
            self.assertEqual(unload.call_count, 2)
            worker.assert_not_called()
            self.assertTrue(spiral.PAUSE.exists())
            spiral.control("resume")
            self.assertFalse(spiral.PAUSE.exists())

    def test_no_accidental_full_planet_download(self):
        with patch.object(planet, "session") as session:
            response = session.return_value.get.return_value.__enter__.return_value
            response.status_code = 200
            with self.assertRaises(ValueError):
                planet.download("url", 3, 5)
            response.raw.read.assert_not_called()
            response.status_code = 206
            response.headers = {"Content-Range": "bytes 5-7/200"}
            response.raw = io.BytesIO(b"abc")
            self.assertEqual(planet.download("url", 3, 5), b"abc")

    def test_quadrants_are_xyz(self):
        reader = Mock()
        reader.get.return_value = b"fixture"

        def features(_):
            return [dict(kind="tree", points=[[0.5, 0.5]])]

        with patch.object(planet, "layers"), patch.dict(planet.build.BASE, {"layer_objects": features}):
            items = planet.objects(reader, 4, 8)
        self.assertEqual(
            [o["points"][0] for o in items], [[0.25, 0.25], [0.75, 0.25], [0.25, 0.75], [0.75, 0.75]]
        )
        reader.get.assert_called_with(15, 9, 17)

    def test_inference_host_must_be_local(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(spiral, "SOURCE", Path(tmp)):
            self.assertEqual(spiral.local_ip(), "127.0.0.1")
            name = Path(tmp) / "ollama-ip.txt"
            for value in ("0.0.0.0", "224.1.1.1", "localhost:8080", "https://example.com"):
                name.write_text(value)
                with self.assertRaises(ValueError):
                    spiral.local_ip()
            name.write_text("127.0.0.1\n")
            self.assertEqual(spiral.local_ip(), "127.0.0.1")

    def test_pause_only_unloads_selected_model(self):
        with patch.object(spiral, "local_client") as factory:
            client = factory.return_value
            other = [{"name": "other"}]
            client.get.return_value.json.side_effect = [
                {"models": other},
                {"models": other},
                {"models": other + [{"name": spiral.MODEL}]},
                {"models": other},
            ]
            spiral.unload()
            client.post.assert_not_called()
            spiral.unload()
            client.post.assert_called_once()
            self.assertEqual(
                client.post.call_args.kwargs["json"],
                {"model": spiral.MODEL, "keep_alive": 0, "stream": False},
            )

    def test_installed_model_does_not_download_again(self):
        with patch.object(spiral, "local_client") as factory:
            client = factory.return_value
            client.get.return_value.json.return_value = {"models": [{"name": spiral.MODEL}]}
            spiral.ensure_model(Mock())
            client.post.assert_not_called()

    def test_crowns_are_deterministic_and_exclude_missing_heights(self):
        try:
            import numpy as np
            import scipy
        except ImportError:
            self.skipTest("Requires optional survey dependencies")
        data = np.zeros((100, 100), dtype="uint8")
        data[10:20, 10:20] = 15
        data[70:80, 40:50] = 255
        first = planet.crowns(data, 7)
        self.assertEqual(first, planet.crowns(data, 7))
        self.assertEqual(len(first), 1)
        self.assertAlmostEqual(first[0][0], 0.15, delta=0.02)
        self.assertGreater(first[0][2], 12)
