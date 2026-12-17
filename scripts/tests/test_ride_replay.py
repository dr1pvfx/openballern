import importlib.util
import tempfile
import unittest
from pathlib import Path
import zlib
from unittest.mock import patch

from scripts.world_tiles import replay


class ReplayTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.path = self.root / "example.gpx"

    def segment(self, times=("12:00:00Z", "12:00:06Z", "12:00:15Z")):
        points = "".join(
            f'<trkpt lat="-0.005" lon="{lon}"><time>2023-02-01T{t}</time></trkpt>'
            for t, lon in zip(times, [0.001, 0.001, 0.002])
        )
        return f"<trkseg>{points}</trkseg>"

    def load(self, segments):
        self.path.write_text(f'<gpx xmlns="http://www.topografix.com/GPX/1/1"><trk>{segments}</trk></gpx>')
        return replay.track(self.path)

    def test_distance_and_pauses(self):
        data = self.load(self.segment())
        self.assertEqual([row[2] for row in data["line"]], [0, 6, 15])
        self.assertEqual(data["line"][1][3], 0)
        self.assertAlmostEqual(data["line"][-1][3], 111.32, places=2)
        self.assertIsNone(data["line"][0][4])

    def test_invalid_timing_and_disconnected_paths(self):
        for segments in [
            self.segment() * 2,
            self.segment(["12:00:02Z", "12:00:01Z"]),
            self.segment(["", ""]),
        ]:
            with self.assertRaises(ValueError):
                self.load(segments)

    @unittest.skipUnless(importlib.util.find_spec("shapely"), "Needs Shapely")
    def test_corridor_has_correct_labels_and_requires_installed_tiles(self):
        data = self.load(self.segment())
        with self.assertRaises(ValueError):
            replay.corridor(data, self.root)
        tile = dict(x=8192, y=8192, credit="test", objects=[])
        # The last sample sits just inside a building footprint.
        outline = [[9000, 22000, 0], [9400, 22000, 0], [9400, 23000, 0], [9000, 23000, 0]]
        source = dict(
            tile=tile,
            lamps=[],
            trees=[],
            solids=[[outline, [[outline]], [[outline]]]],
            look=[],
            credits=[],
            ways=[["secondary", 7, [[0, 0.228], [1, 0.228]]]],
            pro=dict(streets=[dict(index=0, name="Example")]),
        )
        folder = self.root / "8192"
        folder.mkdir()
        encoder = zlib.compressobj(wbits=-15)
        (folder / "8192.atlas").write_bytes(encoder.compress(replay.encode(source)) + encoder.flush())
        records, credits = replay.corridor(data, self.root)
        self.assertEqual(len(records), 1)
        self.assertEqual(len(data["crossings"]), 1)
        self.assertAlmostEqual(data["crossings"][0][1], data["line"][-1][3], places=2)
        self.assertEqual(credits, {"test"})
        self.assertEqual(data["line"][1][-1], "Example")
        with self.assertRaisesRegex(ValueError, "PRO overlay"):
            replay.corridor(data, self.root, original=True)

    def test_compare_keeps_route_and_reorders_original_photos(self):
        data = self.load(self.segment())
        data["line"][0].append("Street")
        data.update(
            tiles=[dict(x=1, y=2, ground="same"), dict(x=1, y=3, ground="pro")],
            credits=["PRO"],
            crossings=[[2, 4]],
        )
        old = [dict(x=1, y=3, ground="old"), dict(x=1, y=2, ground="same")]

        def previous(route, atlas, *, original):
            self.assertTrue(original)
            self.assertEqual(len(route["line"][0]), 6)
            route["line"][0].append("")
            route["crossings"] = []
            return old, {"Archived"}

        with patch.object(replay, "corridor", side_effect=previous):
            replay.add_qwen(data, self.root)
        self.assertEqual(data["line"][0][-1], "Street")
        self.assertEqual(data["crossings"], [[2, 4]])
        self.assertEqual(data["credits"], ["Archived", "PRO"])
        self.assertEqual(data["qwen"][0], dict(x=1, y=2, sharedGround=True))
        self.assertEqual(data["qwen"][1]["ground"], "old")
        self.assertEqual(data["tiles"][1]["ground"], "pro")
        with patch.object(replay, "corridor", return_value=([], set())):
            with self.assertRaisesRegex(ValueError, "whole replay corridor"):
                replay.add_qwen(data, self.root)

    def test_inline_track_text_cannot_close_script(self):
        target = self.root / "view.html"
        license = self.root / "node_modules/three/LICENSE"
        license.parent.mkdir(parents=True)
        license.write_text("test")
        bundle = self.root / "bundle.js"
        bundle.write_text("void 0")
        replay.viewer({"title": "</script><img>"}, bundle, target)
        self.assertNotIn("</script><img>", target.read_text())
        self.assertRaises(FileExistsError, replay.viewer, {}, bundle, target)
