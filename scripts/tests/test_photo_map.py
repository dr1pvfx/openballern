import importlib.util
import io
import json
import math
from pathlib import Path
import runpy
import struct
import tempfile
import unittest
from unittest.mock import MagicMock, Mock, patch
import zipfile


builder = runpy.run_path(str(Path(__file__).parents[1] / 'photo-map.py'))


class PhotoMapTests(unittest.TestCase):
    def test_selects_all_intermediate_cells_without_connecting_separate_segments(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, 'course.gpx')
            path.write_text('<gpx xmlns="urn:example"><trk><trkseg><trkpt lat="53.55" lon="10"/>'
                            '<trkpt lat="53.55" lon="10.01"/></trkseg><trkseg>'
                            '<trkpt lat="53.55" lon="10.03"/></trkseg></trk></gpx>')
            cells, centres = builder['cells_from_gpx'](path, 350)
            x, y = map(int, builder['project'](10, 53.55))
            self.assertIn((x + 4, y), centres)
            self.assertNotIn((x + 14, y), cells)
            self.assertIn((x - 4, y), cells)
            with self.assertRaises(ValueError):
                builder['cells_from_gpx'](path, 1001)
            path.write_text('<gpx><rte><rtept lat="0" lon="0"/></rte></gpx>')
            with self.assertRaises(ValueError):
                builder['cells_from_gpx'](path, 0)

    def test_partial_courses_union_cells_and_report_source_gaps_without_bridging_paths(self):
        with tempfile.TemporaryDirectory() as tmp:
            local, outside = Path(tmp, 'a.gpx'), Path(tmp, 'b.gpx')
            local.write_text('<gpx><rte><rtept lat="53.55" lon="10"/></rte></gpx>')
            outside.write_text('<gpx><trk><trkseg><trkpt lat="53.85" lon="10"/></trkseg></trk></gpx>')
            with self.assertRaisesRegex(ValueError, 'inside Hamburg'):
                builder['courses']([local, outside], 270, False)
            cells, centres = builder['courses']([local, outside, local], 270, True)
            self.assertEqual(len(centres), 2)
            self.assertEqual(len(cells), 98)
            here = tuple(map(int, builder['project'](10, 53.55)))
            entries = {here: ['survey']}
            with self.assertRaisesRegex(ValueError, '--allow-partial'):
                builder['coverage'](cells, centres, entries, False, 270)
            report = builder['coverage'](cells, centres, entries, True, 270)
            self.assertEqual(report, dict(zoom=18, radius=270, requested=sorted(cells), covered=[here],
                                          missing=sorted(cells - {here}), centres=sorted(centres)))
            # The strict default requires centre cells. The buffer may extend past the survey.
            self.assertEqual(len(builder['coverage'](cells, centres, centres, False, 270)['missing']), 96)
            with self.assertRaisesRegex(ValueError, '8192'):
                builder['coverage'](cells, centres, set(range(8193)), True, 270)

    def test_partial_download_only_writes_a_separate_coverage_report(self):
        with tempfile.TemporaryDirectory() as tmp:
            gpx = Path(tmp, 'course.gpx')
            gpx.write_text('<gpx><rte><rtept lat="53.55" lon="10"/></rte></gpx>')
            path = Path(tmp, 'coverage.json')
            point = tuple(map(int, builder['project'](10, 53.55)))
            argv = ['photo-map.py', '--gpx', str(gpx), '--allow-partial', '--radius', '0',
                    '--coverage', str(path), '--download-only']
            download, convert = Mock(), Mock()
            env = dict(Source=Mock(), select=Mock(return_value={point: ['survey']}),
                       fetch=download, write_pack=convert)
            with patch('sys.argv', argv), patch.dict('sys.modules', requests=MagicMock()), \
                    patch.dict(builder['main'].__globals__, env):
                builder['main']()
            download.assert_called_once()
            convert.assert_not_called()
            self.assertEqual(json.loads(path.read_bytes()),
                             dict(zoom=18, radius=0, requested=[list(point)], covered=[list(point)],
                                  centres=[list(point)], missing=[]))

    def test_area_input_is_bounded_and_expands_z14_pairs(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, 'areas.json')
            path.write_text('[[8647,5293],[8647,5293]]')
            cells = builder['cells_from_tiles'](path)
            self.assertEqual(len(cells), 256)
            self.assertIn((8647 * 16 + 15, 5293 * 16), cells)
            for invalid in [[], [[0, 0]] * 33, [[-1, 0]], [[0, 16384]], [[0, True]], [1, 2]]:
                path.write_text(json.dumps(invalid))
                with self.assertRaises(ValueError):
                    builder['cells_from_tiles'](path)

    @unittest.skipUnless(importlib.util.find_spec('requests'), 'Downloader needs requests')
    def test_refuses_full_response_before_reading_large_body(self):
        session = MagicMock()
        response = session.get.return_value.__enter__.return_value
        response.status_code = 200
        response.headers = {}
        with self.assertRaisesRegex(ValueError, 'partial ZIP'):
            builder['Source'](session, Path('.'))
        self.assertTrue(session.get.call_args.kwargs['stream'])
        self.assertEqual(session.get.call_args.kwargs['headers']['Range'], 'bytes=0-0')

    @unittest.skipUnless(importlib.util.find_spec('requests'), 'Downloader needs requests')
    def test_zip_ranges_keep_both_district_fragments_and_cache_only_selected_meshes(self):
        archive = io.BytesIO()
        children = []
        root = Path(builder['ROOT'])
        with zipfile.ZipFile(archive, 'w') as outer:
            for district in ['east', 'west']:
                sub = io.BytesIO()
                with zipfile.ZipFile(sub, 'w', compression=zipfile.ZIP_DEFLATED) as inner:
                    inner.writestr('group/18-138351-84679.b3dm', district)
                    inner.writestr('group/18-138352-84679.b3dm', 'irrelevant')
                outer.writestr(str(root.parent / (district + '.zip')), sub.getvalue())
                region = list(map(math.radians, [9.99, 53.58, 10.01, 53.59]))
                children.append({'content': {'uri': district + '/tileset.json'},
                                 'boundingVolume': {'region': region}})
            outer.writestr(str(root), json.dumps({'root': {'children': children}}))
        data = archive.getvalue()

        def respond(url, headers, stream, timeout):
            left, right = map(int, headers['Range'].split('=')[1].split('-'))
            mock = MagicMock()
            response = mock.return_value.__enter__.return_value
            response.status_code = 206
            response.content = data[left:right + 1]
            response.headers = {'ETag': '"v1"', 'Content-Length': str(right - left + 1),
                                'Content-Range': f'bytes {left}-{right}/{len(data)}'}
            return mock.return_value

        with tempfile.TemporaryDirectory() as tmp, patch('time.sleep'):
            session = MagicMock()
            session.get.side_effect = respond
            source = builder['Source'](session, Path(tmp))
            entries = builder['select'](source, {(138351, 84679)})
            builder['fetch'](source, entries)
            session.get.reset_mock()
            builder['fetch'](source, entries)
            parts = [a.member(i) for a, i in entries[(138351, 84679)]]
            self.assertEqual(parts, [b'east', b'west'])
            session.get.assert_not_called()
            cached = [p.read_bytes() for p in source.cache.iterdir()]
            local_files = [data for data in cached if data.startswith(b'PK\x03\x04') and len(data) > 30]
            self.assertEqual(sum(b'138351-' in data for data in local_files), 2)
            self.assertFalse(any(b'138352-' in data for data in local_files))
            archive, info = entries[(138351, 84679)][0]
            position = archive.start + info.header_offset
            corrupt = next(source.cache.glob(f'{position}-*'))
            corrupt.write_bytes(bytes(corrupt.stat().st_size))
            self.assertEqual(archive.member(info), b'east')
            self.assertEqual(archive.member(info), b'east')
            self.assertEqual(session.get.call_count, 1)
            self.assertEqual(session.get.call_args.kwargs['headers']['If-Match'], '"v1"')

    @unittest.skipUnless(importlib.util.find_spec('numpy'), 'Mesh filtering needs NumPy')
    def test_fragment_filter_welds_uv_seams_for_connectivity_but_leaves_textures_split(self):
        import numpy as np
        # The first two 100 m² faces share a seam with different UVs. Together
        # they must survive alongside the 300 m² surface and a small dense patch.
        vertices = np.array([
            [0, 0, 1, 0, 0], [20, 0, 1, 1, 0], [0, 10, 1, 0, 1],
            [20.0001, 0, 1, 0, 0], [20, 10, 1, 1, 0], [0, 10, 1, 1, 1],
            [0, 0, 30, 0, 0], [2, 0, 30, 1, 0], [0, 1, 30, 0, 1],
            [30, 0, 0, 0, 0], [60, 0, 0, 1, 0], [30, 20, 0, 0, 1],
            [70, 0, 0, 0, 0], *[[70 + i, 1, 0, i / 17, 1] for i in range(18)]
        ], dtype='<f4')
        triangles = np.array([[0, 1, 2], [3, 4, 5], [6, 7, 8], [9, 10, 11],
                              *[[12, 13 + i, 14 + i] for i in range(17)]], dtype='<u4')
        result, indices = builder['remove_fragments'](vertices, triangles)
        self.assertEqual(len(result), len(vertices) - 3)
        self.assertEqual(indices.dtype, np.dtype('<u4'))
        np.testing.assert_array_equal(result[indices], vertices[np.delete(triangles, 2, axis=0)])
        # A small tile with only a tiny fragment still keeps its main component.
        result, indices = builder['remove_fragments'](vertices, triangles[2:3])
        np.testing.assert_array_equal(result[indices], vertices[triangles[2:3]])

    @unittest.skipUnless(importlib.util.find_spec('numpy') and importlib.util.find_spec('PIL'),
                         'Mesh generation needs NumPy and Pillow')
    def test_converts_local_offsets_and_merges_uv_islands_into_a_single_pack(self):
        import numpy as np
        from PIL import Image
        tile, origin, rotation = builder['frame'](138351, 84679)
        np.testing.assert_allclose(builder['project'](tile['longitude'], tile['latitude']),
                                   (138351, 84679))
        expected = np.array([[0, 0, 5], [1, 0, 6], [0, 1, 7]], dtype='f4')
        positions = (expected @ rotation).astype('<f4').tobytes()
        jpeg = io.BytesIO()
        Image.new('RGB', (8, 8), 'red').save(jpeg, format='JPEG')
        data = [positions, struct.pack('<6f', 0, 0, 1, 0, 0, 1), bytes([0, 1, 2, 0, 0, 0]), jpeg.getvalue()]
        features = json.dumps({'RTC_CENTER': origin.tolist()}).encode()
        doc = {
            'nodes': [{'mesh': 0}, {'matrix': [1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1]}],
            'meshes': [{'primitives': [{'indices': 2, 'attributes': {'POSITION': 0, 'TEXCOORD_0': 1}}]}],
            'accessors': [{'bufferView': i, 'componentType': typ, 'count': count, 'type': kind}
                          for i, (typ, count, kind) in enumerate([(5126, 3, 'VEC3'), (5126, 3, 'VEC2'),
                                                                  (5121, 6, 'SCALAR')])],
            'images': [{'bufferView': 3}],
            'bufferViews': [{'buffer': 0, 'byteOffset': sum(map(len, data[:i])), 'byteLength': len(value)}
                            for i, value in enumerate(data)]
        }
        encoded = json.dumps(doc).encode()
        binary = b''.join(data)
        glb = (struct.pack('<4s3I4s', b'glTF', 2, 28 + len(encoded) + len(binary), len(encoded), b'JSON')
               + encoded + struct.pack('<I4s', len(binary), b'BIN\0') + binary)
        mesh = (struct.pack('<4s6I', b'b3dm', 1, 28 + len(features) + len(glb), len(features), 0, 0, 0)
                + features + glb)
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp, 'pack')
            archive = Mock()
            archive.member.return_value = mesh
            entries = {(138351, 84679): [(archive, 0), (archive, 1)]}
            builder['write_pack'](entries, output, 'Example')
            manifest = json.loads((output / 'manifest.json').read_bytes())
            self.assertEqual(manifest['tiles'], [tile])
            self.assertIn('dl-de/by-2-0', manifest['credit'])
            packed = (output / '0.mesh').read_bytes()
            self.assertEqual(struct.unpack_from('<II', packed), (6, 2))
            vertices = np.frombuffer(packed, '<f4', 30, offset=8).reshape(-1, 5)
            np.testing.assert_allclose(vertices[:3, :3], expected, atol=1e-5)
            np.testing.assert_allclose(vertices[:, 3:], [[0, 0], [.5, 0], [0, 1],
                                                         [.5, 0], [1, 0], [.5, 1]])
            self.assertEqual(struct.unpack('<6I', packed[-24:]), tuple(range(6)))
            with Image.open(output / '0.jpg') as image:
                self.assertEqual(image.size, (16, 8))
            with self.assertRaises(ValueError):
                builder['write_pack'](entries, output, 'Another')
            self.assertEqual((output / '0.mesh').read_bytes(), packed)
