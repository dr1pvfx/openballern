import importlib.util
import json
from types import SimpleNamespace
from unittest.mock import patch
import unittest

from scripts.world_tiles import build, pro


class ProTests(unittest.TestCase):
    def test_vision_receives_only_quadrant_counts(self):
        tile = dict(y=8192, credit="PRIVATE", objects=[
            dict(kind="building", height=5, points=[[0, 0], [0.1, 0], [0, 0.1]]),
            dict(kind="building", height=22, points=[[0.8, 0.1], [0.81, 0.1], [0.8, 0.11]]),
            dict(kind="road", points=[[0, 0], [1, 1]]),
        ])
        counts = build.landscape_counts(tile, dict(trees=[[0.1, 0.5, 6, 2], [0.5, 0.8, 4, 2]]))
        self.assertEqual(counts["NW"], dict(footprints=1, large=1, tall=0, crowns=0))
        self.assertEqual(counts["NE"], dict(footprints=1, large=0, tall=1, crowns=0))
        self.assertEqual(counts["SW"]["crowns"], 1)
        self.assertEqual(counts["SE"]["crowns"], 1)
        prompt, schema = build.vision_task(counts)
        self.assertNotIn("PRIVATE", prompt)
        self.assertNotIn("8192", prompt)
        self.assertIn('"tall":1', prompt)
        self.assertEqual(schema, build.vision_task()[1])
        self.assertEqual(schema["required"], ["NW", "NE", "SW", "SE"])

    @unittest.skipUnless(importlib.util.find_spec("PIL"), "Requires imagery")
    def test_worker_sends_one_bounded_qwen_request(self):
        from PIL import Image

        obj = dict(kind="building", height=24, points=[[0.2, 0.1], [0.3, 0.1], [0.3, 0.2]])
        tile = dict(x=1234, y=5678, objects=[obj], credit="PRIVATE")
        args = SimpleNamespace(model="qwen4:35b", ollama_host="localhost", ollama_port=11434)
        classes = dict(SE="mixed", SW="woodland", NE="industrial", NW="concrete")
        with patch.object(build.http.client, "HTTPConnection") as client:
            response = client.return_value.getresponse.return_value
            response.status = 200
            response.read.return_value = json.dumps(dict(message=dict(content=json.dumps(classes))))
            scene = build.finish(args, tile, {}, Image.new("RGB", (256, 256)), measure=False)
            request = client.return_value.request
            request.assert_called_once()
            body = json.loads(request.call_args.args[2])
        self.assertEqual(scene["details"]["look"], ["concrete", "industrial", "woodland", "mixed"])
        self.assertFalse(body["think"])
        self.assertEqual(body["options"]["num_ctx"], 4096)
        self.assertEqual(len(body["messages"][0]["images"]), 1)
        prompt = body["messages"][0]["content"]
        self.assertIn('"tall":1', prompt)
        for private in ("PRIVATE", "1234", "5678"):
            self.assertNotIn(private, prompt)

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

    @unittest.skipUnless(importlib.util.find_spec("shapely"), "Requires survey libraries")
    def test_full_building_survey_keeps_nearby_paint_separate(self):
        ring = [[0.1, 0.1], [0.2, 0.1], [0.2, 0.2]]
        obj = dict(kind="building", points=ring, color="#abcdef")
        facade = dict(index=1, paint="#112233")
        scene = dict(tile=dict(y=8192, objects=[dict(kind="tree"), obj]), credits=[],
                     pro=dict(facades=[facade]))
        outline = [[int(u * 100000), int(v * 100000), 0] for u, v in ring]
        far = [[u + 50000, v, h] for u, v, h in outline]
        solids = [[r, [[r]], [[r]]] for r in (outline, far)]
        pro.surveyed_buildings(scene, solids, "Survey")
        self.assertEqual(scene["credits"], ["Survey"])
        self.assertEqual(scene["pro"]["solidFacades"], [dict(index=0, paint="#112233")])
        self.assertEqual(scene["solids"][0][3], "#abcdef")
        self.assertIsNone(scene["solids"][1][3])
        with self.assertRaises(ValueError):
            pro.surveyed_buildings(scene, solids, "")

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
