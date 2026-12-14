import importlib.util
import json
from pathlib import Path
import runpy
import struct
import tempfile
import unittest
from unittest.mock import patch


@unittest.skipUnless(importlib.util.find_spec('numpy'), 'Sampling the survey needs NumPy')
class HeightTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.builder = runpy.run_path(str(Path(__file__).parents[1] / 'rsve-heights.py'))

    def test_pixel_centres_retain_max_surface_and_leave_unsurveyed_samples_empty(self):
        import numpy as np
        faces = np.array([
            [[0, 0, 1], [4, 0, 5], [0, 4, 9]],
            [[0, 0, 20], [0, 1, 20], [1, 0, 20]],
            [[0, 0, 99], [1, 1, 99], [2, 2, 101]],
            [[125, 125, -2], [300, 125, -2], [125, 300, -2]],
        ], dtype=float)
        grid = self.builder['raster'](faces)
        self.assertEqual(grid.shape, (128, 128))
        self.assertEqual(grid.dtype, np.dtype('<f4'))
        self.assertEqual(grid[0, 0], 20)
        self.assertAlmostEqual(grid[0, 1], 3.5)
        self.assertAlmostEqual(grid[1, 0], 4.5)
        self.assertTrue(np.isnan(grid[1, 3]))
        self.assertEqual(grid[-1, -1], -2)
        np.testing.assert_equal(grid, self.builder['raster'](faces[::-1]))

    def test_reprojects_north_up_and_maps_origin_to_correct_zoom_17_tile(self):
        import numpy as np
        key = 69175, 42339
        tile = self.builder['PHOTO']['frame'](138351, 84679)[0]
        tile['altitude'] = 7
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'manifest.json').write_text(json.dumps(dict(version=1, tiles=[tile])))
            mesh = root / '0.mesh'
            mesh.write_bytes(struct.pack('<II15f3I', 3, 1, 0, 0, 3, 0, 0, 60, 0, 3, 1, 0,
                                         0, -60, 3, 0, 1, 0, 1, 2))
            index = self.builder['tile_index'](root)
            self.assertEqual(index, {key: (mesh, 7)})
            faces = self.builder['triangles'](key, mesh, 7)
            np.testing.assert_allclose(faces[0, 0], (64, 64, 10), atol=1e-6)
            grid = self.builder['raster'](faces)
            self.assertEqual(grid[68, 70], 10)
            self.assertTrue(np.isnan(grid[60, 70]))
            self.assertTrue(np.isnan(grid[68, 60]))
            mesh.write_bytes(mesh.read_bytes()[:-1])
            with self.assertRaisesRegex(ValueError, 'lengths'):
                self.builder['triangles'](key, mesh, 7)

    def test_subcell_route_check_finds_partial_triangle_coverage_between_fixes(self):
        import numpy as np
        with tempfile.TemporaryDirectory() as tmp:
            route = Path(tmp, 'a.gpx')
            route.write_text('<gpx><trk><trkseg><trkpt lat="53.55" lon="10"/>'
                             '<trkpt lat="53.55" lon="10.0025"/></trkseg></trk></gpx>')
            area, _ = self.builder['PHOTO']['cells_from_gpx'](route, 90)
            samples = self.builder['course_samples']([route], area)
        self.assertGreater(sum(map(len, samples.values())), 32)
        # Both endpoints lie over a surface, but the centre of one cell is empty.
        key = (69175, 42339)
        cell = 138351, 84679
        points = {key: [(cell, 68, 66), (cell, 76, 66), (cell, 84, 66)]}
        walls = np.array([[[64, 64, 1], [74, 64, 1], [64, 74, 1]],
                          [[80, 64, 1], [90, 64, 1], [80, 74, 1]]])
        check = self.builder['gaps']
        with patch.dict(check.__globals__, triangles=lambda *args: walls):
            self.assertEqual(check({key: ()}, points), [cell])
            self.assertEqual(check({key: ()}, {key: points[key][::2]}), [])
