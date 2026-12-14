#!/usr/bin/env python3
"""Sample a Hamburg photo pack at zoom-17 pixel centres and check coverage along GPX lines."""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import runpy
import struct
import tempfile

import numpy as np


PHOTO = runpy.run_path(str(Path(__file__).with_name('photo-map.py')))
SIDE = 128
GRID = 1 << 17


def tile_index(pack):
    manifest = json.loads((pack / 'manifest.json').read_bytes())
    if manifest['version'] != 1 or not 1 <= len(manifest['tiles']) <= 8192:
        raise ValueError('Expected a Hamburg photo pack')
    tiles = {}
    for i, tile in enumerate(manifest['tiles']):
        u, v = PHOTO['project'](tile['longitude'], tile['latitude'])
        x, y = int(u // 2), int(v // 2)
        if abs(u - 2 * x - 1) > 1e-6 or abs(v - 2 * y - 1) > 1e-6 or (x, y) in tiles:
            raise ValueError('Use the original 2 × 2 Hamburg cell groups')
        tiles[x, y] = (pack / f'{i}.mesh', tile['altitude'])
    return tiles


def triangles(key, path, altitude):
    """Project local east/north/up vertices back to pixel coordinates and absolute heights."""
    x, y = key
    if path.stat().st_size > 13_000_008:
        raise ValueError('Oversize mesh')
    data = path.read_bytes()
    nv, nf = struct.unpack_from('<II', data)
    if not (1 <= nv <= 350000 and 1 <= nf <= 500000 and len(data) == 8 + 20 * nv + 12 * nf):
        raise ValueError('Invalid mesh lengths')
    vertices = np.frombuffer(data, '<f4', nv * 5, 8).reshape(-1, 5)[:, :3].astype(float)
    indices = np.frombuffer(data, '<u4', nf * 3, 8 + 20 * nv).reshape(-1, 3)
    vertices[:, 2] += altitude
    if indices.max() >= nv or not np.isfinite(vertices).all():
        raise ValueError('Invalid mesh geometry')

    # Undo the builder's local tangent frame and use Bowring's ellipsoid conversion
    # to recover the position of each vertex on the Web Mercator pixel grid.
    _, origin, rotation = PHOTO['frame'](2 * x + 1, 2 * y + 1)
    X, Y, Z = (origin + vertices @ rotation).T
    a, e2 = 6378137, 0.0066943799901413165
    b = a * math.sqrt(1 - e2)
    p = np.hypot(X, Y)
    theta = np.arctan2(Z * a, p * b)
    lat = np.arctan2(Z + e2 / (1 - e2) * b * np.sin(theta)**3,
                     p - e2 * a * np.cos(theta)**3)
    vertices[:, 0] = ((.5 + np.arctan2(Y, X) / math.tau) * GRID - x) * SIDE
    vertices[:, 1] = ((.5 - np.arcsinh(np.tan(lat)) / math.tau) * GRID - y) * SIDE
    return vertices[indices]


def interpolate(faces, ids, x, y):
    """Barycentric heights. Vertical faces and samples outside a face have no value."""
    a, b, c = faces[ids].transpose(1, 0, 2)
    u, v = b - a, c - a
    det = u[:, 0] * v[:, 1] - u[:, 1] * v[:, 0]
    dx, dy = x - a[:, 0], y - a[:, 1]
    with np.errstate(divide='ignore', invalid='ignore'):
        s = (dx * v[:, 1] - dy * v[:, 0]) / det
        t = (dy * u[:, 0] - dx * u[:, 1]) / det
        valid = (det != 0) & (s >= -1e-9) & (t >= -1e-9) & (s + t <= 1 + 1e-9)
        return np.where(valid, a[:, 2] + s * u[:, 2] + t * v[:, 2], np.nan)


def raster(faces):
    heights = np.full((SIDE, SIDE), np.nan, dtype='<f4')
    low = np.ceil(faces[:, :, :2].min(axis=1) - .5).clip(0, SIDE).astype(int)
    high = (np.floor(faces[:, :, :2].max(axis=1) - .5) + 1).clip(0, SIDE).astype(int)
    widths, rows = (high - low).T
    counts = widths * rows
    ends = np.cumsum(counts)
    starts = ends - counts
    # Bound temporary arrays even with large triangles or many overlapping layers.
    batch = 65536
    for start in range(0, ends[-1], batch):
        samples = np.arange(start, min(start + batch, ends[-1]))
        ids = np.searchsorted(ends, samples, side='right')
        offsets = samples - starts[ids]
        x = low[ids, 0] + offsets % widths[ids]
        y = low[ids, 1] + offsets // widths[ids]
        z = interpolate(faces, ids, x + .5, y + .5)
        np.fmax.at(heights, (y, x), z)
    return heights


def course_samples(paths, covered):
    """Group course samples spaced at most 5 m apart in Hamburg by zoom-17 tile."""
    samples = defaultdict(list)
    for path in paths:
        for (a, b), (x, y) in PHOTO['route_edges'](path, partial=True):
            steps = max(1, math.ceil(20 * math.hypot(x - a, y - b)))
            for i in range(1, steps + 1):
                u, v = a + (x - a) * i / steps, b + (y - b) * i / steps
                cell = int(u), int(v)
                if cell in covered:
                    key = cell[0] // 2, cell[1] // 2
                    samples[key].append((cell, u % 2 * SIDE / 2, v % 2 * SIDE / 2))
    return samples


def gaps(tiles, samples):
    """Check exact triangles along the course, independent of raster pixel centres."""
    misses = set()
    for key, points in samples.items():
        if key not in tiles:
            raise ValueError('The supplied coverage report does not match the photo pack')
        faces = triangles(key, *tiles[key])
        x0, y0 = faces[:, :, :2].min(axis=1).T
        x1, y1 = faces[:, :, :2].max(axis=1).T
        for cell, x, y in points:
            if cell in misses:
                continue
            ids = np.flatnonzero((x0 <= x) & (x <= x1) & (y0 <= y) & (y <= y1))
            if not np.isfinite(interpolate(faces, ids, x, y)).any():
                misses.add(cell)
    return sorted(misses)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--pack', type=Path, required=True, help='Photo pack built by photo-map.py')
    parser.add_argument('--output', type=Path, default=Path.home() / '.cache/openballern/rsve-heights')
    parser.add_argument('--gpx', nargs='+', type=Path)
    parser.add_argument('--coverage', type=Path, help='Zoom-18 report from photo-map.py')
    parser.add_argument('--gaps', type=Path, help='Write a new file listing partially covered GPX cells')
    args = parser.parse_args()
    if any((args.gpx, args.coverage, args.gaps)) and not all((args.gpx, args.coverage, args.gaps)):
        parser.error('Supply --gpx, --coverage and --gaps together')
    if args.output.exists() or args.output.is_symlink():
        parser.error('Choose a new height directory')
    tiles = tile_index(args.pack)
    if args.gpx:
        report = json.loads(args.coverage.read_bytes())
        if report['zoom'] != 18:
            parser.error('Use the zoom-18 photo-map.py coverage report')
        covered = set(map(tuple, report['covered']))
        samples = course_samples(args.gpx, covered)
        missing = gaps(tiles, samples)
        args.gaps.parent.mkdir(parents=True, exist_ok=True)
        with args.gaps.open('x') as out:
            json.dump(missing, out)
        print(f'{len(missing)} partial cells from {sum(map(len, samples.values()))} survey samples', flush=True)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.output.parent) as temp:
        for i, (key, source) in enumerate(tiles.items(), 1):
            values = raster(triangles(key, *source))
            np.save(Path(temp, f'{key[0]}-{key[1]}.npy'), values, allow_pickle=False)
            if i % 250 == 0:
                print(f'Sampled {i}/{len(tiles)} tiles', flush=True)
        Path(temp).rename(args.output)
    print(f'Wrote {len(tiles)} height rasters in {args.output}')


if __name__ == '__main__':
    main()
