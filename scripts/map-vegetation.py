#!/usr/bin/env python3
"""Clip public OpenStreetMap extracts to the bundled courses' zoom-14 tiles."""
import argparse
from collections import Counter
from functools import partial
import json
import math
from pathlib import Path
import re
import runpy
import zlib


ROOT = Path(__file__).resolve().parents[1]
POINTS = {
    ('natural', 'tree'): 'tree', ('amenity', 'bench'): 'bench',
    ('amenity', 'bicycle_parking'): 'bicycle_parking', ('highway', 'bus_stop'): 'bus_stop',
    ('amenity', 'post_box'): 'post_box', ('amenity', 'waste_basket'): 'waste_basket',
    ('barrier', 'bollard'): 'bollard',
}
LINES = {('natural', 'tree_row'): 'tree_row', ('barrier', 'hedge'): 'hedge'}
AREAS = {
    ('landuse', 'orchard'): 'orchard', ('landuse', 'vineyard'): 'vineyard',
    ('natural', 'scrub'): 'scrub', ('natural', 'wetland'): 'wetland',
    ('landuse', 'meadow'): 'meadow', ('leisure', 'garden'): 'garden',
    ('leisure', 'pitch'): 'pitch',
}
LEAVES = {
    'leaf_type': ('broadleaved', 'needleleaved'),
    'leaf_cycle': ('deciduous', 'evergreen', 'semi_deciduous', 'semi_evergreen'),
}


def regions(tracks=None):
    coverage = runpy.run_path(str(ROOT / 'scripts/map-tiles.py'))['regions']
    if tracks is not None:
        if sum(path.stat().st_size for path in tracks) > 32 * 1024 * 1024:
            raise ValueError('Combined GPX input must be at most 32 MiB')
        keys = set(coverage(tracks))
        if len(keys) > 1024:
            raise ValueError('Use shorter courses covering at most 1024 tiles')
        return keys
    resources = ROOT / 'Resources'
    keys = {tuple(map(int, path.stem.split('-'))) for path in (resources / 'RSVE/Maps').glob('*.map')}
    return keys.union(coverage([resources / 'Hamburg.gpx']))


def position(lon, lat, *, trig=math):
    return ((lon + 180) * 16384 / 360,
            (1 - trig.asinh(trig.tan(trig.radians(lat))) / math.pi) * 8192)


def attributes(tags):
    # Unknown units, ranges, combined values and free text stay out of the pack.
    result = {}
    for key, limit in [('height', 120), ('diameter_crown', 60)]:
        value = tags.get(key)
        if value and re.fullmatch(r'[0-9]{1,3}(?:\.[0-9]{1,3})? ?m?', value):
            number = float(value.rstrip('m'))
            if 0 < number <= limit:
                result[key] = number
    for key, allowed in LEAVES.items():
        value = tags.get(key)
        if value in allowed:
            result[key] = value
    return result


def pieces(geometry, linear):
    """Produce simple rings without filling islands or dropping large features."""
    from shapely import box

    if geometry.is_empty:
        return
    if hasattr(geometry, 'geoms'):
        for part in geometry.geoms:
            yield from pieces(part, linear)
    elif linear and geometry.geom_type == 'LineString':
        coords = list(geometry.coords)
        for start in range(0, len(coords) - 1, 255):
            yield coords[start:start+256]
    elif not linear and geometry.geom_type == 'Polygon' and geometry.area > 1e-12:
        if not geometry.interiors and len(geometry.exterior.coords) <= 257:
            yield list(geometry.exterior.coords)[:-1]
            return
        # Bisect a hole when present. Each cut opens at least that hole.
        # For long outlines, bisect the longest axis until each ring fits.
        a, b, c, d = geometry.bounds
        u, v, w, h = geometry.interiors[0].bounds if geometry.interiors else (a, b, c, d)
        if w - u >= h - v:
            mid = (u + w) / 2
            boxes = (box(a, b, mid, d), box(mid, b, c, d))
        else:
            mid = (v + h) / 2
            boxes = (box(a, b, c, mid), box(a, mid, c, d))
        for half in boxes:
            yield from pieces(geometry.intersection(half), False)


def local(coords, x, y):
    points = []
    for u, v in coords:
        point = (round(max(0, min(1, u-x)), 6), round(max(0, min(1, v-y)), 6))
        if not points or point != points[-1]:
            points.append(point)
    return points


def clip(geometry, linear, tiles):
    from shapely import box, make_valid

    a, b, c, d = map(math.floor, geometry.bounds)
    if not geometry.is_valid:
        geometry = make_valid(geometry)
    for x in range(a, c+1):
        for y in range(b, d+1):
            if (x, y) not in tiles:
                continue
            clipped = geometry.intersection(box(x, y, x+1, y+1))
            for coords in pieces(clipped, linear):
                points = local(coords, x, y)
                if not linear:
                    if points and points[0] == points[-1]:
                        points.pop()
                    area = sum(i*l-j*k for (i, j), (k, l) in zip(points, points[1:]+points[:1]))
                    if abs(area) <= 1e-12:
                        continue
                    if area < 0:
                        points.reverse()
                if len(points) >= (2 if linear else 3):
                    yield (x, y), points


def collect(tiles, sources):
    import numpy as np
    import osmium
    from shapely import from_wkb, transform

    project = partial(position, trig=np)
    factory = osmium.geom.WKBFactory()
    pool = osmium.io.ThreadPool(2)
    seen = set()
    for path in sources:
        print(f'Reading {path.name}', flush=True)
        reader = osmium.FileProcessor(path, thread_pool=pool).with_areas(
            osmium.filter.TagFilter(*AREAS)).with_filter(
                osmium.filter.TagFilter(*POINTS, *LINES, *AREAS))
        for item in reader:
            if item.is_node():
                kind = next((name for (tag, val), name in POINTS.items() if item.tags.get(tag) == val), None)
                if not kind or (kind, item.id) in seen:
                    continue
                p = position(item.lon, item.lat)
                key = math.floor(p[0]), math.floor(p[1])
                if key not in tiles:
                    continue
                parts = [(key, local([p], *key))]
            elif item.is_way() or item.is_area():
                linear = item.is_way()
                kinds = LINES if linear else AREAS
                kind = next((name for (tag, val), name in kinds.items() if item.tags.get(tag) == val), None)
                if not kind or (kind, item.id) in seen:
                    continue
                try:
                    data = factory.create_linestring(item.nodes) if linear else factory.create_multipolygon(item)
                except (osmium.InvalidLocationError, RuntimeError):
                    # An extract can be missing nodes of ways across its border.
                    continue
                geometry = transform(from_wkb(data), project, interleaved=False)
                parts = clip(geometry, linear, tiles)
            else:
                continue
            # Neighboring OSM extracts overlap. Area IDs encode whether
            # the source is a way or a relation. Non-area IDs are per type.
            for key, points in parts:
                seen.add((kind, item.id))
                unique = (kind, tuple(points))
                if unique not in tiles[key]:
                    extra = {} if item.is_node() and kind != 'tree' else attributes(item.tags)
                    tiles[key][unique] = dict(kind=kind, points=points, **extra)


def encode(key, features):
    objects = [features[index] for index in sorted(features)]
    x, y = key
    raw = json.dumps(dict(version=1, x=x, y=y, objects=objects),
                     separators=(',', ':'), allow_nan=False).encode()
    compressor = zlib.compressobj(9, wbits=-15)
    data = compressor.compress(raw) + compressor.flush()
    counts = len(objects), sum(len(obj['points']) for obj in objects), len(raw), len(data)
    if any(n > limit for n, limit in zip(counts, (15000, 50000, 2097152, 524288))):
        raise ValueError(f'Tile {key} exceeds object, point or byte limit: {counts}')
    return data, counts


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sources', type=Path, nargs='+', help='Local .osm.pbf extracts, in preference order')
    parser.add_argument('--tracks', type=Path, nargs='+', help='Limit output to these GPX courses (1024 tiles max)')
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    tiles = {key: {} for key in sorted(regions(args.tracks))}
    collect(tiles, args.sources)
    if not any(tiles.values()):
        parser.error('No matching OpenStreetMap features. Check the regional extract and course coverage.')
    counts, sizes = Counter(), []
    args.output.mkdir(parents=True, exist_ok=True)
    for key, features in tiles.items():
        data, stats = encode(key, features)
        x, y = key
        (args.output / f'{x}-{y}.veg').write_bytes(data)
        sizes.append(stats)
        counts.update(obj['kind'] for obj in features.values())
    print(f'{len(tiles)} tiles, {sum(n[-1] for n in sizes)} bytes')
    print('Max objects, points, raw bytes and compressed bytes:', *map(max, zip(*sizes)))
    print('Objects:', dict(sorted(counts.items())))


if __name__ == '__main__':
    main()
