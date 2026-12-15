import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zlib

from scripts.world_tiles import build, export, hotspots, planet


def sample(x, y):
    tile = dict(x=x, y=y, version=1, style="game", heights=[10] * 4225, objects=[], credit="Test")
    return zlib.compress(build.encode(dict(tile=tile, details={})))


class HotspotsTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.out = self.root / "output"
        self.bundle = self.root / "bundle.js"
        self.bundle.write_text("void 0")
        licence = self.root / "node_modules/three/LICENSE"
        licence.parent.mkdir(parents=True)
        licence.write_text("Test")
        (self.root / "Routes").mkdir()
        (self.root / "Credits.txt").write_text("Local sources")
        self.gpx = self.root / "Routes/Ride.gpx"
        self.gpx.write_text('<gpx><trk><trkseg><trkpt lat="45" lon="6"><ele>100</ele></trkpt>'
                            '<trkpt lat="45" lon="6.01"><ele>160</ele></trkpt></trkseg></trk></gpx>')

    def test_regional_overlay_references_only_catalog_courses(self):
        path = self.root / "regions.json"
        catalog = {"Ride": ["Local", "Hills", ""]}
        region = dict(name="Coast", courses=["Ride"], land=[[[0, 0], [1, 0], [1, 1]]],
                      places=[[0, 1, "Village", "left"]])
        self.assertEqual(hotspots.read_regions(self.root, catalog), [])
        path.write_text(json.dumps([region]))
        self.assertEqual(hotspots.read_regions(self.root, catalog), [region])
        for bad in (dict(courses=[]), dict(courses=["Missing"]), dict(courses=["Ride", "Ride"]),
                    dict(land=[]), dict(places=[[0, -100, "Town", "right"]]), dict(name="Europe")):
            path.write_text(json.dumps([dict(region, **bad)]))
            with self.assertRaises(ValueError):
                hotspots.read_regions(self.root, catalog)

    def test_normal_viewer_retains_bounds(self):
        rows = [(x, 0, sample(x, 0)) for x in range(10)]
        with self.assertRaisesRegex(ValueError, "nine"):
            export.viewer(rows, self.out, self.bundle, "Test")
        with self.assertRaisesRegex(ValueError, "requires a route"):
            export.viewer(rows, self.out, self.bundle, "Test", corridor=True)

    @unittest.skipUnless(importlib.util.find_spec("defusedxml"), "optional GPX reader")
    def test_overlap_builds_once_and_catalog_is_safe(self):
        (self.root / "Routes/A & B.gpx").write_bytes(self.gpx.read_bytes())
        meta = ["Local", "Hills", "</script>"]
        (self.root / "courses.json").write_text(json.dumps({"Ride": meta, "A & B": meta}))
        with patch.object(hotspots, "build_cell", side_effect=lambda folder, x, y: sample(x, y)) as make:
            hotspots.generate(self.root, self.root, self.bundle, self.out)
            with self.assertRaises(FileExistsError):
                hotspots.generate(self.root, self.root, self.bundle, self.out)
        keys = json.loads((self.out / "tiles.json").read_bytes())
        self.assertEqual(len(keys), make.call_count)
        self.assertEqual(len(keys), len(list((self.out / "Atlas").glob("*/*.atlas"))))
        html = (self.out / "Atlas.html").read_text()
        self.assertIn("A%20%26%20B", html)
        self.assertIn(r"\u003c/script>", html)
        flight = (self.out / "Fly/Ride.html").read_text()
        self.assertIn('"cells": ' + json.dumps(keys), flight)
        self.assertIn("Local sources", flight)

    @unittest.skipUnless(importlib.util.find_spec("defusedxml"), "optional GPX reader")
    def test_missing_height_and_gaps_never_publish_partial_pack(self):
        (self.root / "courses.json").write_text(json.dumps({"Ride": ["Local", "Hills", ""]}))
        gpx = self.gpx.read_text()
        for bad in (gpx.replace("6.01", "6.5"), gpx.replace("<ele>100</ele>", "")):
            self.gpx.write_text(bad)
            with self.assertRaises(ValueError):
                hotspots.generate(self.root, self.root, self.bundle, self.out)
            self.assertFalse(self.out.exists())

    def test_render_closed_raceways_as_road(self):
        from types import SimpleNamespace
        feature = dict(properties=dict(kind_detail="raceway"), geometry=dict(type="LineString"))
        module = SimpleNamespace(decode=lambda *a, **kw: {"roads": dict(extent=4096, features=[feature])})
        with patch.dict("sys.modules", mapbox_vector_tile=module), patch.object(build, "inflate"):
            [(name, layer)] = planet.layers(b"")
        self.assertEqual(build.BASE["category"](name, layer["features"][0]["properties"]), "road")
