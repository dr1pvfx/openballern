import importlib.util
import unittest

from scripts.world_tiles import pro


class ProTests(unittest.TestCase):
    def test_roads_keep_matching_metadata_and_geometry(self):
        path = [[0, 0], [1, 1]]
        row = ["primary_link", 6.5, path, "Main Street", "asphalt", True]
        ways, attributes = pro.road_layers([row, row, ["path", 2, path, "", "fine_gravel", False]])
        self.assertEqual(ways, [["primary", 6.5, path], ["path", 2, path]])
        self.assertEqual(
            attributes,
            [
                dict(index=0, name="Main Street", bridge=True, surface="paved"),
                dict(index=1, surface="unpaved"),
            ],
        )

    def test_unknowns_stay_unknown(self):
        self.assertIsNone(pro.colour("not-a-colour"))
        self.assertEqual(pro.colour("#ABCDEF"), "#abcdef")
        for value in ("nan", "9999", "-2", "two", "inf", None):
            self.assertIsNone(pro.number(value))
        self.assertEqual(pro.number("6.2 m"), 6.2)

    @unittest.skipUnless(
        importlib.util.find_spec("shapely")
        and importlib.util.find_spec("PIL")
        and importlib.util.find_spec("numpy"),
        "Requires survey libraries",
    )
    def test_matching_measurements_override_estimates(self):
        from PIL import Image

        ring = [[0.1, 0.1], [0.3, 0.1], [0.3, 0.2], [0.1, 0.2]]
        adjacent = [[0.29, 0.1], [0.5, 0.1], [0.5, 0.2], [0.29, 0.2]]
        obj = dict(kind="building", points=ring, height=5)
        osm = [[ring, {"building:levels": "3", "building:material": "brick"}]]
        survey = [
            [adjacent, {"height": "89"}],
            [ring, {"height": "11", "roof:height": "2", "roof:shape": "gabled"}],
        ]
        roofs, facades, count = pro.houses([obj], osm, Image.new("RGB", (512, 512), "#995533"), survey)
        self.assertEqual(count, 1)
        self.assertEqual(obj["height"], 11)
        self.assertEqual(obj["color"], "#995533")
        self.assertEqual(roofs[0][3:6], [1, 11, 2])
        self.assertEqual(facades, [dict(index=0, material="brick")])
        self.assertEqual(pro.houses([obj], [], None, survey[:1]), ([], [], 0))

    @unittest.skipUnless(importlib.util.find_spec("scipy"), "Requires canopy libraries")
    def test_trunk_keeps_crown_measurement(self):
        trees = [[0.5, 0.5, 14, 7]]
        pro.trees(trees, {(0.50001, 0.5), (0.1, 0.2)}, 8192)
        self.assertEqual(trees, [[0.50001, 0.5, 14, 7], [0.1, 0.2, 0, 0]])

    @unittest.skipUnless(
        importlib.util.find_spec("PIL")
        and importlib.util.find_spec("numpy")
        and importlib.util.find_spec("shapely"),
        "Requires image libraries",
    )
    def test_missing_aerial_preserves_low_resolution_source(self):
        import base64
        import io
        from pathlib import Path
        import tempfile
        from PIL import Image

        data = io.BytesIO()
        Image.new("RGB", (256, 256), "#998877").save(data, "JPEG")
        with tempfile.TemporaryDirectory() as directory:
            image, credits = pro.photo(Path(directory), {}, 42, 42, base64.b64encode(data.getvalue()))
            self.assertEqual(image.size, (256, 256))
            self.assertFalse(credits)
            building = dict(kind="building", height=5, points=[[0, 0], [1, 0], [0, 1]])
            pro.houses([building], [], image)
            self.assertNotIn("color", building)
