import json
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit


ortho = runpy.run_path(str(Path(__file__).parents[1] / 'rsve-ortho.py'))


class RSVEOrthoTests(unittest.TestCase):
    def test_plans_bundled_tracks_as_a_union_of_zoom18_grids(self):
        tracks = sorted((ortho['ROOT'] / 'Resources/RSVE/Tracks').glob('*.gpx'))
        cells = ortho['plan'](tracks, 270)
        self.assertEqual(len(cells), 531)
        detail = ortho['plan'](tracks, 270, detail=True)
        self.assertEqual(len(detail), 17408)
        self.assertEqual({(x//8, y//8) for x, y in detail}, set(cells))
        self.assertEqual(set.union(*cells.values()), {p.stem for p in tracks})
        self.assertEqual(cells, ortho['plan'](reversed(tracks), 270))
        self.assertIn('Nikolausfahrt', cells[17287, 10576])
        self.assertIn('Deichrundfahrt', cells[17309, 10614])
        self.assertEqual(cells, ortho['plan'](tracks, 250))

    def test_sparse_segments_and_separate_courses(self):
        with tempfile.TemporaryDirectory() as folder:
            gpx = Path(folder, 'ride.gpx')
            gpx.write_text('<gpx xmlns="urn:example"><trk><trkseg>'
                           '<trkpt lat="53.55" lon="10.0"/><trkpt lat="53.55" lon="10.05"/>'
                           '</trkseg><trkseg><trkpt lat="53.55" lon="10.1"/></trkseg></trk></gpx>')
            tiles = ortho['plan']([gpx], 0)
            x, y = map(int, ortho['xyz'](53.55, 10.0))
            self.assertIn((x+3, y), tiles)
            self.assertNotIn((x+7, y), tiles)
            self.assertIn((x+9, y), tiles)
            for radius in (-1, 501):
                with self.assertRaises(ValueError):
                    ortho['plan']([gpx], radius)
            for bad in ['<gpx/>', '<gpx><trkseg><trkpt lat="0" lon="0"/></trkseg></gpx>']:
                gpx.write_text(bad)
                with self.assertRaises(ValueError):
                    ortho['plan']([gpx], 250)

    def test_report_must_cover_the_same_supertiles(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder, 'coverage.json')
            path.write_text(json.dumps({'zoom': 18, 'requested': [[8, 24], [15, 31], [16, 32]]}))
            ortho['check_coverage'](path, {(1, 3), (2, 4)})
            for bad in [{}, {'zoom': 17, 'requested': []},
                        {'zoom': 18, 'requested': [[True, 1]]}, {'zoom': 18, 'requested': [[8, 24]]}]:
                path.write_text(json.dumps(bad))
                with self.assertRaises(ValueError):
                    ortho['check_coverage'](path, {(1, 3), (2, 4)})

    def test_aligned_wms_extents_and_hamburg_open_year(self):
        def query(provider, x, y):
            return parse_qs(urlsplit(ortho['url'](provider, x, y)).query)

        x, y = 17287, 10576
        for key in ('HH', 'SH', 'NI'):
            data = query(key, x, y)
            self.assertEqual(data['CRS'], ['EPSG:3857'])
            self.assertEqual(data['WIDTH'], ['2048'])
            self.assertEqual(data['HEIGHT'], ['2048'])
            self.assertEqual(data['FORMAT'], ['image/jpeg'])
            self.assertEqual(data.get('TIME'), ['2024'] if key == 'HH' else None)
            box = data['BBOX'][0].split(',')
            self.assertEqual(box[2], query(key, x+1, y)['BBOX'][0].split(',')[0])
            self.assertEqual(box[1], query(key, x, y+1)['BBOX'][0].split(',')[3])
            self.assertAlmostEqual(float(box[0]), 1104362.184664, places=5)
            self.assertAlmostEqual(float(box[3]), 7103140.164485, places=5)

    def test_partial_source_falls_back_and_complete_sources_are_reused(self):
        select = ortho['select']
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            x, y = 17287, 10576
            hh = ortho['raw_path'](cache, 'HH', x, y)
            sh = ortho['raw_path'](cache, 'SH', x, y)
            for path in [hh, sh]:
                path.parent.mkdir(parents=True)
                path.write_bytes(b'cached')
            with patch.dict(select.__globals__, {'coverage': lambda p: .5 if p == hh else 1}), \
                    patch('subprocess.run') as network:
                self.assertEqual(select(cache, x, y), 'SH')
                self.assertEqual(select(cache, x, y), 'SH')
                network.assert_not_called()
            self.assertTrue(ortho['output_path'](cache, x, y).samefile(sh))
            self.assertEqual(hh.read_bytes(), b'cached')

    def test_invalid_download_leaves_no_temporary_or_replacement_file(self):
        request = ortho['request']

        def reject(path):
            raise ValueError('not a JPEG')

        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            path = ortho['raw_path'](cache, 'HH', 17287, 10576)
            path.parent.mkdir(parents=True)
            path.write_bytes(b'damaged')
            with patch.dict(request.__globals__, {'coverage': reject}), patch('time.sleep'), \
                    patch('subprocess.run') as network, self.assertRaises(ValueError):
                request('HH', 17287, 10576, cache)
            self.assertEqual(network.call_count, 1)
            self.assertEqual(path.read_bytes(), b'damaged')
            self.assertEqual(list(path.parent.iterdir()), [path])

    def test_audit_writes_sources_only_after_every_tile_passes(self):
        audit = ortho['audit']
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp)
            cells = [(17287, 10576), (17274, 10564)]
            metadata = cache / 'sources.json'
            with patch.dict(audit.__globals__, {'audit_tile': lambda _, x, y: 'HH' if x == 17287 else 'SH'}), \
                    patch('builtins.print'), patch('subprocess.run') as network:
                audit(cells, cache)
                network.assert_not_called()
            expected = {'zoom': 15, 'pixels': 2048, 'tiles': {'17287/10576': 'HH', '17274/10564': 'SH'}}
            self.assertEqual(json.loads(metadata.read_text()), expected)

            def missing(_, x, y):
                if x == 17274:
                    raise ValueError('missing tile')
                return 'NI'

            with patch.dict(audit.__globals__, {'audit_tile': missing}), self.assertRaises(ValueError):
                audit(cells, cache)
            self.assertEqual(json.loads(metadata.read_text()), expected)


if __name__ == '__main__':
    unittest.main()
