import importlib.util
import json
from pathlib import Path
import runpy
import unittest
from unittest.mock import Mock, patch
import zlib


requirements = ('numpy', 'pyproj', 'PIL', 'scipy', 'cv2', 'shapely')
available = all(importlib.util.find_spec(m) for m in requirements)
if available:
    import numpy as np
    b = runpy.run_path(str(Path(__file__).parents[1] / 'rsve-survey.py'))


@unittest.skipUnless(available, 'Install the optional survey builder dependencies')
class SurveyTests(unittest.TestCase):
    def test_georeferencing(self):
        x, y = 138299.55, 84595.47
        np.testing.assert_allclose(b['xyz'](*b['utm'](x, y)), (x, y), rtol=0, atol=1e-6)
        self.assertEqual(b['quadkey'](269, 164), '120201301')
        self.assertLessEqual(len(b['CREDIT'].encode()), 512)

    def test_roof_measurement_and_color_resist_neighbouring_vegetation(self):
        ring = np.array([[0.5, 0.5], [0.5, 0.8], [0.8, 0.8], [0.8, 0.5]])
        survey = Mock()
        house = dict(shape=2, outline=ring, roofs=[[[[0, 0, 6], [0, 1, 6], [1, 1, 10]]]])
        survey.houses.side_effect = lambda x, y: [house] if (x, y) == (0, 0) else []
        footprints = b['Footprints'](survey, 0, 0)
        self.assertEqual(footprints.match(ring + 0.01), (2, 10, 4))
        self.assertIsNone(footprints.match(ring + 0.2))
        image = np.full((512, 512, 3), [50, 180, 51], dtype=np.uint8)
        self.assertEqual(b['roof_rgb'](image, ring), -1)
        image[130:200, 130:200] = [190, 90, 60]
        self.assertEqual(b['roof_rgb'](image, ring), 0xbe5a3c)

    def test_tree_centres_are_repeatable_and_clipped_to_the_corridor(self):
        cover = np.zeros((272, 272), dtype=np.float32)
        cover[55:70, 50:65] = 16
        cover[145:170, 150:165] = 25
        first = list(b['crowns'](cover, 16, 8, {(0, 0)}))
        self.assertEqual(first, list(b['crowns'](cover, 16, 8, {(0, 0)})))
        self.assertEqual(len(first), 1)
        u, v, h, width = first[0]
        self.assertTrue(0 < u < v < 1 / 16 and 15 <= h <= 16 and 1 <= width <= 12)
        self.assertEqual(json.loads(zlib.decompress(b['packed'](first), -15)), first)


    def test_game_records_reference_original_object_indexes_and_mask_trees_inside_houses(self):
        from collections import Counter
        survey = Mock()
        survey.image.return_value = np.full((512, 512, 3), [160, 94, 72], dtype=np.uint8)
        cover = np.zeros((272, 272), dtype=np.float32)
        cover[55:70, 50:65] = 16
        cover[100:120, 100:120] = 12
        survey.trees.return_value = cover
        survey.houses.return_value = []
        outline = [[0.016, 0.016], [0.016, 0.039], [0.039, 0.039], [0.039, 0.016]]
        objects = [{'kind': 'park'}, {'kind': 'building', 'points': outline}]
        builder = b['game_tile']
        stats = Counter()
        with patch.dict(builder.__globals__, game=lambda x, y: (None, objects)):
            tile = builder(survey, 8645, 5280, {(8645*8, 5280*8): {(0, 0)}}, stats)
        data = json.loads(zlib.decompress(tile, -15))
        self.assertEqual(data['roofs'], [[1, 0.0275, 0.0275, -1, 0, 0, 0xa05e48]])
        self.assertEqual(len(data['trees']), 1)
        self.assertGreater(data['trees'][0][0], 0.039)
        self.assertEqual((stats['footprints'], stats['colors'], stats['crowns']), (1, 1, 1))
