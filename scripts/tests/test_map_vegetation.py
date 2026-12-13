import importlib.util
import json
from pathlib import Path
import runpy
import tempfile
import unittest
import zlib


builder = runpy.run_path(str(Path(__file__).parents[1] / 'map-vegetation.py'))


class VegetationTests(unittest.TestCase):
    def test_custom_coverage_excludes_premade_tiles_and_caps_large_batches(self):
        regions = builder['regions']
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp, 'personal.gpx')
            path.write_text('<gpx><trk><trkseg><trkpt lat="0" lon="0"/></trkseg></trk></gpx>')
            keys = regions([path, path])
            self.assertEqual(keys, {(8191, 8191), (8192, 8191), (8191, 8192), (8192, 8192)})
            self.assertTrue(keys.isdisjoint(regions()))
            many = ''.join(f'<trkseg><trkpt lat="0" lon="{n/10}"/></trkseg>' for n in range(600))
            path.write_text('<gpx><trk>' + many + '</trk></gpx>')
            with self.assertRaisesRegex(ValueError, '1024'):
                regions([path])

    def test_only_supported_dimensions_and_leaf_tags_are_exported(self):
        attributes = builder['attributes']
        self.assertEqual(attributes({'height': '8.5 m', 'diameter_crown': '5',
                                    'leaf_type': 'broadleaved', 'leaf_cycle': 'deciduous',
                                    'name': 'private', 'note': 'free text'}),
                         dict(height=8.5, diameter_crown=5, leaf_type='broadleaved', leaf_cycle='deciduous'))
        for value in ('17 ft', '1;2', '1-2', '-1', '0', '1200', 'nan', 'unknown'):
            self.assertEqual(attributes(dict(height=value, diameter_crown=value, leaf_type=value)), {})

    @unittest.skipUnless(importlib.util.find_spec('osmium') and importlib.util.find_spec('shapely'),
                         'Rebuild uses optional pyosmium and Shapely')
    def test_extract_clips_across_tiles_and_deduplicates_overlapping_sources(self):
        # The Greenwich meridian is a tile boundary at every zoom level.
        xml = """<osm version="0.6">
          <node id="1" lat="0.01" lon="-0.01"><tag k="natural" v="tree"/>
            <tag k="height" v="10"/><tag k="name" v="Example"/></node>
          <node id="2" lat="0.01" lon="0.01"/>
          <node id="3" lat="0.02" lon="0.01"/>
          <node id="4" lat="0.02" lon="-0.01"/>
          <node id="5" lat="0.02" lon="0"><tag k="natural" v="tree"/></node>
          <node id="6" lat="0.015" lon="-0.01"><tag k="amenity" v="bench"/>
            <tag k="height" v="2"/><tag k="name" v="Example"/></node>
          <way id="1"><nd ref="1"/><nd ref="2"/><tag k="natural" v="tree_row"/></way>
          <way id="2"><nd ref="3"/><nd ref="4"/><tag k="barrier" v="hedge"/></way>
          <way id="3"><nd ref="1"/><nd ref="2"/><nd ref="3"/><nd ref="4"/><nd ref="1"/>
            <tag k="landuse" v="orchard"/></way>
        </osm>"""
        tiles = {(8191, 8191): {}, (8192, 8191): {}}
        with tempfile.TemporaryDirectory() as tmp:
            source = Path(tmp, 'sample.osm')
            source.write_text(xml)
            builder['collect'](tiles, [source, source])
        for key, features in tiles.items():
            data, _ = builder['encode'](key, features)
            tile = json.loads(zlib.decompress(data, -15))
            objects = tile['objects']
            if key[0] == 8191:
                bench = objects.pop(0)
                self.assertEqual(set(bench), {'kind', 'points'})
                self.assertEqual(bench['kind'], 'bench')
            self.assertEqual([o['kind'] for o in objects], ['hedge', 'orchard', 'tree', 'tree_row'])
            tree = objects[2]
            if key[0] == 8191:
                self.assertEqual(tree['height'], 10)
                self.assertNotIn('name', tree)
                self.assertEqual(objects[3]['points'][-1][0], 1)
            else:
                self.assertEqual(tree['points'][0][0], 0)
                self.assertEqual(objects[3]['points'][0][0], 0)

    @unittest.skipUnless(importlib.util.find_spec('shapely'), 'Rebuild uses optional Shapely')
    def test_holes_are_preserved_and_long_lines_are_split(self):
        from shapely import LineString, Polygon, box, union_all
        shape = box(0, 0, 1, 1).difference(box(.2, .3, .7, .8))
        parts = [Polygon(ring) for _, ring in builder['clip'](shape, False, {(0, 0)})]
        self.assertTrue(shape.equals(union_all(parts)))
        line = LineString((i, i % 2) for i in range(600))
        segments = list(builder['pieces'](line, True))
        self.assertEqual([len(s) for s in segments], [256, 256, 90])
        self.assertEqual(segments[0][-1], segments[1][0])

    def test_bundled_pack_coverage_and_limits(self):
        directory = builder['ROOT'] / 'Resources/Vegetation'
        files = {tuple(map(int, f.stem.split('-'))): f for f in directory.glob('*.veg')}
        self.assertEqual(set(files), builder['regions']())
        areas, lines = set(builder['AREAS'].values()), set(builder['LINES'].values())
        nodes = set(builder['POINTS'].values())
        found = set()
        for key, path in files.items():
            with self.subTest(tile=path.name):
                data = path.read_bytes()
                self.assertLessEqual(len(data), 524288)
                raw = zlib.decompress(data, -15)
                self.assertLessEqual(len(raw), 2097152)
                root = json.loads(raw)
                objects = root.pop('objects')
                self.assertEqual(root, dict(version=1, x=key[0], y=key[1]))
                self.assertLessEqual(len(objects), 15000)
                self.assertLessEqual(sum(len(o['points']) for o in objects), 50000)
                positions = set()
                for obj in objects:
                    kind, points = obj.pop('kind'), obj.pop('points')
                    found.add(kind)
                    self.assertLessEqual(len(points), 256)
                    self.assertTrue(all(0 <= u <= 1 and 0 <= v <= 1 for u, v in points))
                    self.assertTrue(all(a != b for a, b in zip(points, points[1:])))
                    if kind in nodes:
                        self.assertEqual(len(points), 1)
                        self.assertNotIn((kind, tuple(points[0])), positions)
                        positions.add((kind, tuple(points[0])))
                        if kind != 'tree':
                            self.assertFalse(obj)
                    elif kind in lines:
                        self.assertGreaterEqual(len(points), 2)
                    else:
                        self.assertGreaterEqual(len(points), 3)
                        self.assertNotEqual(points[0], points[-1])
                    self.assertLessEqual(set(obj), {'height', 'diameter_crown', *builder['LEAVES']})
                    for tag, values in builder['LEAVES'].items():
                        if tag in obj:
                            self.assertIn(obj[tag], values)
                    for tag, limit in [('height', 120), ('diameter_crown', 60)]:
                        if tag in obj:
                            self.assertTrue(0 < obj[tag] <= limit)
        self.assertLessEqual(found, areas | lines | nodes)
        self.assertLessEqual(nodes | lines, found)
