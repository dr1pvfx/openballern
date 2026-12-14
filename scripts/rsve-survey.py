#!/usr/bin/env python3
"""Build a local RSVE photo map and small game scenery hints from public surveys."""
import argparse
from collections import defaultdict
from functools import lru_cache
import json
import math
from pathlib import Path
import runpy
import shutil
import struct
import tempfile
import time
from urllib.parse import urlparse
import zlib

import numpy as np
from PIL import Image
from pyproj import Transformer

ROOT = Path(__file__).resolve().parents[1]
SH = 'https://geodaten.schleswig-holstein.de/gaialight-sh/_apps/dladownload/'
LOD_INDEX = SH + 'single.php?file=LOD2_SH_Massendownload.geojson&id=4'
SIZE = 1 << 18
UNIT = 2 * math.pi * 6378137 / SIZE
TO_UTM = Transformer.from_crs(3857, 25832, always_xy=True)
FROM_UTM = Transformer.from_crs(25832, 3857, always_xy=True)


def utm(x, y):
    return TO_UTM.transform((x - SIZE / 2) * UNIT, (SIZE / 2 - y) * UNIT)


def xyz(x, y):
    a, b = FROM_UTM.transform(x, y)
    return a / UNIT + SIZE / 2, SIZE / 2 - b / UNIT


def grid(cells):
    """Kilometre tiles touching the survey corridor, with a building margin."""
    x, y = np.asarray(list(cells), dtype=float).T
    keys = set()
    for dx in (-0.6, 1.6):
        for dy in (-0.6, 1.6):
            e, n = utm(x + dx, y + dy)
            keys.update(zip((e // 1000).astype(int), (n // 1000).astype(int)))
    return sorted(keys)


def fetch(cells, dest):
    """Request only indexed SH downloads. Resume completed tiles by filename."""
    import requests
    dest.mkdir(parents=True, exist_ok=True)
    session = requests.Session()
    session.headers.update({'User-Agent': 'openballern/1.0 local survey builder'})
    index = dest / 'lod2.json'
    if not index.exists():
        r = session.get(LOD_INDEX, timeout=60)
        r.raise_for_status()
        index.write_bytes(r.content)
    entries = json.loads(index.read_bytes())['features']
    links = {divmod(int(f['properties']['id']) - 320000000, 10000): f['properties']['data_link']
             for f in entries}
    keys = [k for k in grid(cells) if k in links]
    failed = []
    for i, key in enumerate(keys):
        url = links[key]
        if not url.startswith(SH + 'massen.php?file=LoD2_') or urlparse(url).hostname != urlparse(SH).hostname:
            raise ValueError('Unexpected LoD2 download host or file')
        path = dest / f'{key[0]}-{key[1]}.xml'
        if path.exists():
            continue
        if i % 10 == 0:
            print(f'LoD2 {i+1}/{len(keys)}', flush=True)
        for retry in range(4):
            time.sleep(0.18 if not retry else 5 * retry)
            try:
                with session.get(url, timeout=80, stream=True) as response:
                    response.raise_for_status()
                    tmp = path.with_suffix('.partial')
                    with tmp.open('wb') as out:
                        for chunk in response.iter_content(256 * 1024):
                            out.write(chunk)
                            if out.tell() > 256 * 1024**2:
                                raise ValueError('Large tile')
                with tmp.open('rb') as f:
                    if b'CityModel' not in f.read(2048):
                        raise ValueError('Expected CityGML')
                tmp.replace(path)
                break
            except (requests.RequestException, ValueError) as error:
                if retry == 3:
                    print('Failed', path.name, error, flush=True)
                    failed.append(path.name)
    if failed:
        raise ValueError(f'Could not download {len(failed)} tiles. Retry to resume.')
    print(f'{len(keys)} LoD2 tiles available')


CHM = 'https://dataforgood-fb-data.s3.amazonaws.com/forests/v1/alsgedi_global_v6_float/chm/'
CREDIT = ('Freie und Hansestadt Hamburg, Landesbetrieb Geoinformation und Vermessung (LGV), '
          '3D-Mesh 2022 + DOP 2024 dl-de/by-2-0 · ©GeoBasis-DE/LVermGeo SH/CC BY 4.0 (Quelle verändert) · '
          '© GeoBasis-DE/LGLN 2026 CC BY 4.0 · WRI & Meta canopy 2024 CC BY 4.0 (imagery © 2016 Maxar) · '
          'https://creativecommons.org/licenses/by/4.0/ · '
          'OpenFreeMap © OpenMapTiles © OpenStreetMap contributors ODbL · Mapzen EU-DEM · '
          'Daten geändert · https://github.com/dr1pvfx/openballern/blob/dev/RSVESurvey.md')


def quadkey(x, y):
    """The WRI/Meta canopy archive uses zoom-9 quadkeys."""
    return ''.join(str(((x >> b) & 1) + 2 * ((y >> b) & 1)) for b in range(8, -1, -1))


def fetch_canopy(cells, dest):
    import requests
    dest.mkdir(parents=True, exist_ok=True)
    for key in sorted({quadkey(x // 512, y // 512) for x, y in cells}):
        target = dest / (key + '.tif')
        if target.exists():
            continue
        tmp = target.with_suffix('.partial')
        with requests.get(CHM + target.name, stream=True, timeout=100) as r:
            r.raise_for_status()
            with tmp.open('wb') as out:
                for part in r.iter_content(1024 * 1024):
                    out.write(part)
                    if out.tell() > 2 * 1024**3:
                        raise ValueError('Large canopy raster')
        tmp.replace(target)


def polygons(obj, kind):
    for surface in obj.findall('./{*}boundedBy/{*}' + kind + 'Surface'):
        for poly in surface.findall('.//{*}Polygon'):
            rings = []
            for coords in poly.findall('.//{*}posList'):
                values = np.fromstring(coords.text, dtype=float, sep=' ').reshape(-1, 3)
                if len(values) >= 4 and np.isfinite(values).all() and np.array_equal(values[0], values[-1]):
                    rings.append(values[:-1])
            if rings:
                yield rings


def buildings(path, centres):
    """Partition survey solids once, preserving roof facets, courtyards and walls."""
    from lxml import etree
    for _, node in etree.iterparse(str(path), tag='{*}cityObjectMember', events=('end',),
                                   resolve_entities=False, no_network=True):
        for obj in node.iter():
            if not isinstance(obj.tag, str) or obj.tag.split('}')[-1] not in ('Building', 'BuildingPart'):
                continue
            bases = list(polygons(obj, 'Ground'))
            roofs = list(polygons(obj, 'Roof'))
            if not bases or not roofs:
                continue
            outline = bases[0][0]
            x, y = xyz(*outline[:, :2].mean(axis=0))
            cell = int(x / 2), int(y / 2)
            if cell not in centres:
                continue
            base = float(np.min(outline[:, 2]))
            shape = {'1000': 0, '3100': 1, '3200': 2, '3300': 2, '3500': 3}.get(obj.findtext('./{*}roofType'), -1)

            def convert(ring):
                a, b = xyz(ring[:, 0], ring[:, 1])
                return np.column_stack((a - cell[0] * 2, b - cell[1] * 2,
                                        ring[:, 2] - base)).round(6).tolist()
            facets = [[convert(r) for r in polygon] for polygon in roofs]
            walls = [[convert(r) for r in polygon] for polygon in polygons(obj, 'Wall')]
            yield cell, dict(outline=convert(outline), shape=shape, roofs=facets, walls=walls)
        node.clear()
        while node.getprevious() is not None:
            del node.getparent()[0]


def partition(cells, source, output):
    centres = {(x // 2, y // 2) for x, y in cells}
    if output.exists():
        raise ValueError('Use a new folder for the building index')
    output.parent.mkdir(exist_ok=True, parents=True)
    files = sorted(source.glob('*.xml'))
    if not files:
        raise ValueError('No LoD2 data')
    count = 0
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        for i, file in enumerate(files):
            batches = defaultdict(list)
            for cell, house in buildings(file, centres):
                batches[cell].append(house)
                count += 1
            for (x, y), batch in batches.items():
                with (Path(temp) / f'{x}-{y}.jsonl').open('a') as f:
                    for house in batch:
                        print(json.dumps(house, separators=(',', ':')), file=f)
            if i % 25 == 0:
                print(f'Building files {i+1}/{len(files)} · {count} solids', flush=True)
        Path(temp).rename(output)
    print(f'{count} LoD2 building solids')


def groups(cells):
    result = defaultdict(set)
    for x, y in cells:
        result[x // 2, y // 2].add((x % 2, y % 2))
    return result


@lru_cache(maxsize=12)
def game(x, y):
    file = ROOT / 'Resources' / 'RSVE' / 'Maps' / f'{x}-{y}.map'
    data = json.loads(zlib.decompress(file.read_bytes(), -15))
    return np.asarray(data['heights']).reshape(65, 65), data['objects']


def elevation(samples, x, y):
    # A zoom-18 tile spans four intervals of the game height grid.
    u = np.clip(x * 4, 0, 64)
    v = np.clip(y * 4, 0, 64)
    i = np.minimum(u.astype(int), 63)
    j = np.minimum(v.astype(int), 63)
    a, b = u - i, v - j
    return ((1 - b) * ((1 - a) * samples[j, i] + a * samples[j, i + 1])
            + b * ((1 - a) * samples[j + 1, i] + a * samples[j + 1, i + 1]))


def axes(x, y):
    """Centre of a 2×2 group, plus true east and south metres per zoom-18 cell."""
    lon = (2 * x + 1) / SIZE * 360 - 180
    lat = math.atan(math.sinh(math.pi * (1 - 2 * (2 * y + 1) / SIZE)))
    e2 = 0.00669437999014
    k = 1 - e2 * math.sin(lat)**2
    east = UNIT * math.cos(lat) / math.sqrt(k)
    south = east * (1 - e2) / k
    return dict(latitude=math.degrees(lat), longitude=lon, altitude=0), east, south


class Survey:
    def __init__(self, ortho, canopy, solids):
        self.ortho, self.canopy, self.solids = ortho, canopy, solids

    @lru_cache(maxsize=12)
    def photo(self, x, y):
        with Image.open(self.ortho / '15' / str(x) / f'{y}.jpg') as im:
            if im.size != (2048, 2048):
                raise ValueError('Expected 2048² zoom-15 orthophotos')
            return np.array(im.convert('RGB'))

    @lru_cache(maxsize=4)
    def raster(self, x, y):
        import rasterio
        return rasterio.open(self.canopy / (quadkey(x, y) + '.tif'))

    def prepare(self, cells):
        # Source TIFFs have 65,536-pixel strips. Walk scanlines once, so a
        # neighbourhood query later does not repeatedly inflate entire rows.
        from rasterio.windows import Window
        for x, y in sorted(groups(cells), key=lambda p: (p[0] // 256, p[1], p[0])):
            path = self.canopy / f'{x}-{y}.npy'
            if path.exists():
                continue
            src = self.raster(x // 256, y // 256)
            unit = UNIT * 512 / 65536
            west = ((x // 256) * 512 - SIZE / 2) * UNIT
            north = (SIZE / 2 - (y // 256) * 512) * UNIT
            if (src.crs.to_epsg() != 3857 or src.shape != (65536, 65536)
                    or not np.allclose(src.transform[:6], (unit, 0, west, 0, -unit, north), rtol=0, atol=1e-4)):
                raise ValueError('Unexpected canopy grid')
            tile = src.read(1, window=Window(x % 256 * 256, y % 256 * 256, 256, 256))
            with path.with_suffix('.tmp').open('wb') as f:
                np.save(f, np.where(tile <= 85, tile, 0))
            path.with_suffix('.tmp').replace(path)

    @lru_cache(maxsize=64)
    def canopy_tile(self, x, y):
        return np.load(self.canopy / f'{x}-{y}.npy', allow_pickle=False)

    def trees(self, x, y):
        # A shared margin keeps crowns continuous across model tiles.
        result = np.pad(self.canopy_tile(x, y), 8, mode='edge')
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                if dx == dy == 0:
                    continue
                try:
                    tile = self.canopy_tile(x + dx, y + dy)
                except FileNotFoundError:
                    continue
                a = [slice(248, 256), slice(None), slice(8)]
                b = [slice(8), slice(8, 264), slice(264, 272)]
                result[b[dy+1], b[dx+1]] = tile[a[dy+1], a[dx+1]]
        return result.astype(np.float32)

    def image(self, x, y):
        u, v = x % 4 * 512, y % 4 * 512
        return self.photo(x // 4, y // 4)[v:v+512, u:u+512]

    @lru_cache(maxsize=32)
    def houses(self, x, y):
        path = self.solids / f'{x}-{y}.jsonl'
        if path.exists():
            with path.open() as f:
                return [json.loads(line) for line in f]
        return []



# 2x2 groups are about 181 m wide at these latitudes. Each terrain vertex
# references an ortho pixel. A separate strip supplies walls hidden from above.
STEPS = 96
PAD = 32
WIDTH = 512 + 2 * PAD
WALL_BOTTOM = WIDTH + 128
HEIGHT = WALL_BOTTOM + 96


def atlas(survey, x, y):
    result = np.pad(survey.image(x, y), ((PAD, PAD + HEIGHT - WIDTH), (PAD, PAD), (0, 0)), mode='edge')
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            if dx == dy == 0:
                continue
            try:
                photo = survey.image(x + dx, y + dy)
            except FileNotFoundError:
                continue
            a = [slice(-PAD, None), slice(None), slice(PAD)]
            b = [slice(PAD), slice(PAD, WIDTH-PAD), slice(WIDTH-PAD, WIDTH)]
            result[b[dy+1], b[dx+1]] = photo[a[dy+1], a[dx+1]]
    # Restrained brick and plaster elevations. Wall UVs scale by metres.
    j, i = np.indices((128, WIDTH))
    swatch = i // (WIDTH // 8)
    wall = np.array([[155, 94, 74], [212, 204, 187], [128, 83, 67], [184, 176, 163]])[swatch % 4]
    wall = wall - (j % 16 == 0)[..., None] * 10
    glass = (abs(i % 12 - 6) <= 3) & (abs(j % 16 - 8) <= 4)
    wall[glass] = (173, 175, 166)
    glass &= (abs(i % 12 - 6) <= 2) & (abs(j % 16 - 8) <= 3) & (i % 12 != 6)
    wall[glass] = (65, 75, 82)
    # The unlit photo shader expects illumination in the texture. Give each
    # material a sunlit and a shaded side, with a darker plinth at ground level.
    light = np.where(swatch < 4, 0.94, 0.73) * np.clip(1 - (j-106)/24, 0.6, 1)
    result[WIDTH:WALL_BOTTOM] = wall * light[..., None]
    result[WALL_BOTTOM:] = (86, 66, 50)
    return result


@lru_cache(maxsize=16)
def terrain_indices(cells):
    row, col = np.indices((STEPS, STEPS))
    keep = np.zeros_like(row, dtype=bool)
    for dx, dy in cells:
        keep |= ((row // (STEPS // 2) == dy) & (col // (STEPS // 2) == dx))
    nw = (row[keep] * (STEPS + 1) + col[keep]).ravel()
    sw = nw + STEPS + 1
    return np.vstack((np.stack((nw, sw, nw+1), axis=1), np.stack((sw, sw+1, nw+1), axis=1)))


def ortho_uv(x, y):
    return np.clip(PAD + x * 256, 1, WIDTH-1) / WIDTH, np.clip(PAD + y * 256, 1, WIDTH-1) / HEIGHT


def terrain(x, y, cells, gaps):
    import cv2
    from scipy.ndimage import map_coordinates
    _, east, south = axes(x, y)
    u, v = np.meshgrid(*[np.linspace(0, 2, STEPS+1)] * 2)
    ground = elevation(game(x//8, y//8)[0], x % 8 * 2 + u, y % 8 * 2 + v)
    z = ground
    faces = terrain_indices(tuple(sorted(cells)))
    if gaps:
        # Keep a low underlay only where the Hamburg scan actually has holes.
        # Overlap by one grid step so a coarse mask doesn't leave cracks.
        heights = np.load(gaps / f'{x}-{y}.npy', allow_pickle=False)
        hole = cv2.dilate((~np.isfinite(heights)).astype('uint8'), np.ones((5, 5), 'uint8'))
        keep = map_coordinates(hole, [v*64-0.5, u*64-0.5], mode='nearest', order=0).astype(bool)
        faces = faces[keep.ravel()[faces].any(axis=1)]
        z = ground - 2
    s, t = ortho_uv(u, v)
    vertices = np.stack(((u-1)*east, (1-v)*south, z, s, t), axis=2).reshape(-1, 5)
    # Crop vertex bounds, too. The app uses them to choose a visible page.
    if len(cells) < 4 or gaps:
        used, indices = np.unique(faces, return_inverse=True)
        return vertices[used], indices.reshape(-1, 3)
    return vertices, faces


def facet(polygon, roof, base, east, south, material):
    import mapbox_earcut
    coords = np.concatenate(polygon)
    x, y, z = coords.T
    e, n = (x - 1) * east, (1 - y) * south
    if roof:
        projection = np.column_stack((e, n))
        u, v = ortho_uv(x, y)
    else:
        # Project a vertical face along its longest horizontal direction.
        along = e if np.ptp(e) >= np.ptp(n) else n
        along = (along - along.min()) * math.hypot(np.ptp(e), np.ptp(n)) / max(0.001, np.ptp(along))
        z = np.where(z < 0.1, z - 2, z)
        projection = np.column_stack((along, z))
        shade = 4 if np.ptp(n) > np.ptp(e) else 0
        bays = min(5, max(1, round(float(along.max()) / 2.8)))
        # A narrow return wall gets uninterrupted brickwork.
        scale = bays * 12 / along.max() if along.max() >= 1.8 else 0
        u = ((material + shade) * WIDTH / 8 + 1 + along * scale) / WIDTH
        v = (WALL_BOTTOM - 16 - np.clip(z * 5, -12, 108)) / HEIGHT
    ends = np.cumsum([len(ring) for ring in polygon], dtype=np.uint32)
    faces = mapbox_earcut.triangulate_float64(projection, ends).reshape(-1, 3)
    return np.column_stack((e, n, z + base, u, v)), faces


def mesh(vertices, faces):
    vertices = np.ascontiguousarray(vertices, dtype='<f4')
    faces = np.ascontiguousarray(faces, dtype='<u4')
    # The loader rejects an entire pack on a single zero-area triangle.
    a, b, c = vertices[faces, :3].transpose(1, 0, 2)
    faces = faces[(np.cross(b-a, c-a)**2).sum(axis=1) > 1e-12]
    if (not 3 <= len(vertices) <= 350000 or not 1 <= len(faces) <= 500000
            or not np.isfinite(vertices).all() or np.any(abs(vertices[:, :3]) > [600, 600, 1000])
            or np.any((vertices[:, 3:] < 0) | (vertices[:, 3:] > 1))):
        raise ValueError('Invalid photo tile')
    return struct.pack('<II', len(vertices), len(faces)) + vertices.tobytes() + faces.tobytes()


def model(survey, x, y, cells, folder, index, gaps=None):
    origin, east, south = axes(x, y)
    houses = [] if gaps else list(survey.houses(x, y))
    land, faces = terrain(x, y, cells, gaps)
    if not len(faces):
        return None, 0
    vertices, triangles = [land], [faces]
    count = len(land)
    included = 0
    heights = game(x//8, y//8)[0]
    for i, house in enumerate(houses):
        cx, cy = np.asarray(house['outline'])[:, :2].mean(axis=0)
        if (int(cx), int(cy)) not in cells:
            continue
        base = elevation(heights, x % 8 * 2 + cx, y % 8 * 2 + cy)
        for key in ('roofs', 'walls'):
            for poly in house[key]:
                points, indices = facet(poly, key == 'roofs', base, east, south, i % 4)
                vertices.append(points)
                triangles.append(indices + count)
                count += len(points)
        included += 1
    image = atlas(survey, x, y)
    if not gaps:
        trees = grove(survey.trees(x, y), image, x, y, cells, houses, heights)
        if trees is not None:
            vertices.append(trees[0])
            triangles.append(trees[1] + count)
    (folder / f'{index}.mesh').write_bytes(mesh(np.concatenate(vertices), np.concatenate(triangles)))
    Image.fromarray(image).save(folder / f'{index}.jpg', quality=92, subsampling=0)
    return origin, included



def crowns(cover, x, y, cells, window=17):
    """Sparse local maxima from canopy heights, in the parent game tile."""
    from scipy.ndimage import gaussian_filter, maximum_filter, uniform_filter
    smooth = gaussian_filter(cover, 1.65)
    # Break ties on integer-valued plateaux deterministically.
    signal = smooth + np.random.default_rng((x << 17) + y).uniform(0, 0.02, smooth.shape)
    peaks = (smooth >= 3.5) & (maximum_filter(signal, size=window) == signal)
    yy, xx = np.nonzero(peaks[8:-8, 8:-8])
    # Canopy occupancy within a roughly 10 m window estimates open-grown width.
    occupation = uniform_filter((cover > 2).astype(np.float32), size=15)
    for i, j in zip(xx.tolist(), yy.tolist()):
        if (i // 128, j // 128) not in cells:
            continue
        height = float(smooth[8+j, 8+i])
        density = float(occupation[8+j, 8+i])
        width = max(1.7, min(12, 0.64 * height, 11 * math.sqrt(max(0, density))))
        yield [round((x % 8 + (i + 0.5)/256)/8, 7), round((y % 8 + (j + 0.5)/256)/8, 7),
               round(height, 1), round(width, 1)]


@lru_cache(maxsize=4)
def band_faces(rows, sides):
    a = np.arange((rows - 1) * sides)
    b = a + 1 - (a % sides == sides - 1) * sides
    return np.vstack((np.stack((a, b, b+sides), axis=1), np.stack((a, b+sides, a+sides), axis=1)))


def grove(cover, image, x, y, cells, houses, heights):
    """Keep the ground continuous and put the leaves on freestanding crowns."""
    import cv2
    for house in houses:
        ring = np.asarray(house['outline'])[:, :2]
        cv2.fillPoly(cover, [np.rint(ring * 128 + 7.5).astype(np.int32)], 0)
    trees = list(crowns(cover, x, y, cells, window=13))
    if not trees:
        return None
    _, east, south = axes(x, y)
    u, v, h, diameter = np.asarray(trees).T
    h = np.minimum(h, 38)
    base = elevation(heights, u*16, v*16)
    px, py = u*16 - x % 8 * 2, v*16 - y % 8 * 2
    count = len(trees)
    rng = np.random.default_rng((y << 17) + x)
    # Each swatch uses the aerial pixels around one measured crown. Reuse
    # swatches in dense woodland, reserving the first square for trunk bark.
    swatch = np.arange(count) % (3 * (WIDTH//32) - 1) + 1
    sx, sy = (swatch % (WIDTH//32))*32, WALL_BOTTOM + (swatch // (WIDTH//32))*32
    for i in range(min(count, swatch.max())):
        a, b = round(PAD + px[i]*256), round(PAD + py[i]*256)
        r = max(4, round(diameter[i] * 1.15))
        patch = image[b-r:b+r, a-r:a+r].astype(float)
        red, green, blue = patch.transpose(2, 0, 1)
        foliage = (green > blue * 1.1) & (green > red * 0.96) & (green < 180)
        patch[~foliage] = np.median(patch[foliage], axis=0) if foliage.any() else [76, 91, 56]
        color = cv2.resize(patch, (32, 32))
        light = np.linspace(1.12, 0.54, 32)[:, None] * rng.uniform(0.78, 1.19, (32, 32))
        image[sy[i]:sy[i]+32, sx[i]:sx[i]+32] = np.clip(color * light[:, :, None], 0, 255)

    vertices, triangles = [], []
    offset = 0

    def band(e, n, z, s, t):
        nonlocal offset
        data = np.stack(np.broadcast_arrays(e, n, z, s, t), axis=-1)
        rows, sides = data.shape[1:3]
        indices = band_faces(rows, sides)
        triangles.append((indices + (offset + np.arange(count) * rows * sides)[:, None, None]).reshape(-1, 3))
        vertices.append(data.reshape(-1, 5))
        offset += count * rows * sides

    cx = ((px - 1) * east)[:, None, None]
    cy = ((1 - py) * south)[:, None, None]
    floor, height, radius = (m[:, None, None] for m in (base, h, diameter/2))
    theta = np.arange(5) * math.tau / 5
    trunk = height * np.array([0.019, 0.009])[None, :, None]
    band(cx + trunk*np.cos(theta), cy + trunk*np.sin(theta),
         floor + np.stack((-np.ones_like(height), height * 0.65), axis=1).reshape(count, 2, 1),
         16/WIDTH, (WALL_BOTTOM+16)/HEIGHT)
    # Irregular overlapping clusters give the crown a silhouette when seen
    # from the saddle. The lower branches stay well above the road surface.
    phase = rng.uniform(0, math.tau, (count, 1, 1))
    for i in range(3):
        azimuth = phase + i * 2.4
        angle = np.arange(9) * math.tau / 9 + azimuth
        width = radius * (0.87 if not i else 0.61)
        span = width * np.array([0, 0.76, 1, 0.73, 0])[None, :, None] * rng.uniform(0.72, 1.18, (count, 5, 9))
        reach = radius * (0.47 if i else 0)
        z = np.array([0.31, 0.42, 0.64, 0.86, 1])[None, :, None]
        z = z + rng.uniform(-0.06, 0.06, span.shape) * (span > 0)
        band(cx + reach*np.cos(azimuth) + span*np.cos(angle),
             cy + reach*np.sin(azimuth) + span*np.sin(angle),
             floor + height * (z if not i else z*0.75 + 0.02*i),
             (sx[:, None, None] + 16 + 13*np.cos(angle)) / WIDTH,
             (sy[:, None, None] + 2 + 28*(1-z)/0.69) / HEIGHT)
    return np.concatenate(vertices), np.concatenate(triangles)


class Footprints:
    """Only transfer survey measurements between substantially overlapping buildings."""
    def __init__(self, survey, x, y):
        from shapely import Polygon, STRtree
        shapes, self.houses = [], []
        for j in range(y-1, y+2):
            for i in range(x-1, x+2):
                for house in survey.houses(i, j):
                    points = np.asarray(house['outline'])[:, :2] + [2*(i-x), 2*(j-y)]
                    if np.any(points.max(axis=0) < -0.5) or np.any(points.min(axis=0) > 2.5):
                        continue
                    shape = Polygon(points)
                    if shape.is_valid:
                        shapes.append(shape)
                        self.houses.append(house)
        self.index = STRtree(shapes)

    def match(self, ring):
        from shapely import Polygon
        shape = Polygon(ring)
        best, winner = 0.42, None
        if not shape.is_valid:
            return None
        for i in self.index.query(shape):
            poly = self.index.geometries[i]
            overlap = shape.intersection(poly).area
            score = overlap / max(1e-10, shape.area + poly.area - overlap)
            if score > best:
                best, winner = score, self.houses[i]
        if winner is None:
            return None
        heights = [p[2] for polygon in winner['roofs'] for p in polygon[0]]
        top = max(heights)
        if not 1 <= top <= 500:
            return None
        rise = max(0, top - min(heights)) if winner['shape'] > 0 else 0
        return winner['shape'], round(top, 2), round(rise, 2)


def sample_region(pixels, points, margin):
    """Rasterize only the bounding rectangle, leaving space for a ground sample."""
    import cv2
    pts = np.rint(points * (len(pixels) / 2) - 0.5).astype(np.int32)
    left, top = np.maximum(pts.min(axis=0) - margin, 0)
    right, bottom = np.minimum(pts.max(axis=0) + margin + 1, len(pixels))
    area = pixels[top:bottom, left:right]
    mask = np.zeros(area.shape[:2], np.uint8)
    cv2.fillPoly(mask, [pts - [left, top]], 1)
    return area, mask


def roof_rgb(pixels, points):
    import cv2
    area, mask = sample_region(pixels, points, 2)
    rgb = area[cv2.erode(mask, np.ones((5, 5), np.uint8)).astype(bool)].astype(int)
    r, g, b = rgb.T
    keep = (g < r*1.14 + 5) & (rgb.max(axis=1) > 38) & (rgb.min(axis=1) < 225)
    if keep.sum() < max(12, 0.4 * len(rgb)):
        return -1
    r, g, b = map(int, np.median(rgb[keep], axis=0))
    return r * 65536 + g * 256 + b


def scan_height(scan, points):
    """Robust local estimates from the Hamburg mesh, excluding the roof margin."""
    import cv2
    area, mask = sample_region(scan, points, 7)
    roof = cv2.erode(mask, np.ones((3, 3), np.uint8)).astype(bool)
    outside = ~cv2.dilate(mask, np.ones((5, 5), np.uint8)).astype(bool)
    inside = area[roof & np.isfinite(area)]
    around = area[outside & np.isfinite(area)]
    if len(inside) < 12 or len(around) < 16:
        return None
    low, high = map(float, np.percentile(inside, [15, 90]))
    ground = float(np.percentile(around, 15))
    height = high - ground
    if not (2 <= low - ground and height <= 180):
        return None
    if high - low <= 0.8:
        return 0, round(height, 2), 0
    if 1.35 <= high - low <= min(8, height * 0.55):
        return 1, round(height, 2), round(high - low, 2)
    return -1, round(height, 2), 0


def packed(value):
    raw = json.dumps(value, separators=(',', ':'), ensure_ascii=False, allow_nan=False).encode()
    writer = zlib.compressobj(9, wbits=-15)
    data = writer.compress(raw) + writer.flush()
    if len(raw) > 4194304 or len(data) > 2097152:
        raise ValueError('Survey detail too large')
    return data



def game_tile(survey, gx, gy, tiles, scans, stats):
    import cv2
    roofs, trees = [], []
    buildings_by_tile = defaultdict(list)
    obstruction = np.zeros((2048, 2048), np.uint8)
    for i, obj in enumerate(game(gx, gy)[1]):
        if obj['kind'] != 'building':
            continue
        points = np.asarray(obj['points'])
        cv2.fillPoly(obstruction, [np.rint(points * 2048 - 0.5).astype(np.int32)], 1)
        mid = (points.min(axis=0) + points.max(axis=0)) / 2
        x, y = (mid * 8).astype(int)
        buildings_by_tile[gx*8+x, gy*8+y].append((i, mid, points*16 - [x*2, y*2]))
    obstruction = cv2.dilate(obstruction, np.ones((3, 3), np.uint8))
    for (x, y), cells in sorted(tiles.items()):
        for tree in crowns(survey.trees(x, y), x, y, cells):
            if not obstruction[int(tree[1]*2048), int(tree[0]*2048)]:
                trees.append(tree)
        if (x, y) not in buildings_by_tile:
            continue
        photo = survey.image(x, y)
        source = scans / f'{x}-{y}.npy'
        scan = np.load(source, allow_pickle=False) if source.exists() else None
        index = Footprints(survey, x, y)
        for i, mid, points in buildings_by_tile[x, y]:
            if (int(mid[0]*16) % 2, int(mid[1]*16) % 2) not in cells:
                continue
            stats['footprints'] += 1
            shape = index.match(points)
            if shape:
                stats['solids'] += 1
            elif scan is not None:
                shape = scan_height(scan, points)
                if shape:
                    stats['scan'] += 1
            color = roof_rgb(photo, points)
            if color != -1:
                stats['colors'] += 1
            if shape or color != -1:
                roofs.append([i, *mid.round(7).tolist(), *(shape or (-1, 0, 0)), color])
    if len(trees) > 20000:
        # Even subsampling across the tile, including the last cells.
        trees = [trees[i*len(trees)//20000] for i in range(20000)]
    stats['roofs'] += len(roofs)
    stats['crowns'] += len(trees)
    if roofs or trees:
        return packed(dict(version=1, x=gx, y=gy, credit=CREDIT, roofs=roofs, trees=trees))
    return None


def details(survey, cells, scans, folder):
    tiles = defaultdict(dict)
    for (x, y), parts in groups(cells).items():
        tiles[x // 8, y // 8][x, y] = parts
    stats = defaultdict(int)
    for i, ((gx, gy), pieces) in enumerate(sorted(tiles.items())):
        data = game_tile(survey, gx, gy, pieces, scans, stats)
        if data:
            (folder / f'{gx}-{gy}.detail').write_bytes(data)
            stats['files'] += 1
        if i % 20 == 0:
            print(f'Game tiles {i+1}/{len(tiles)}', dict(stats), flush=True)
    print(dict(stats))


def finish_pack(folder, tiles):
    if not 1 <= len(tiles) <= 8192:
        raise ValueError('Unexpected pack length')
    manifest = dict(version=1, name='RSVE · Hamburg & Umgebung', credit=CREDIT, tiles=tiles)
    data = json.dumps(manifest, ensure_ascii=False).encode()
    size = len(data) + sum(p.stat().st_size for p in folder.iterdir())
    if size > 8 * 1024**3 or len(data) > 2 * 1024**2:
        raise ValueError('Photo pack too large')
    (folder / 'manifest.json').write_bytes(data)
    print(f'{len(tiles)} photo tiles, {size / 1024**2:.1f} MiB')


def add_models(survey, cells, folder, tiles, gaps=None):
    todo = groups(cells)
    count = 0
    for i, (x, y) in enumerate(sorted(todo, key=lambda p: (p[0]//4, p[1]//4, p))):
        origin, buildings = model(survey, x, y, todo[x, y], folder, len(tiles), gaps)
        if origin:
            tiles.append(origin)
            count += buildings
        if i % 250 == 0:
            print(f'Terrain {i+1}/{len(todo)} · {count} solids', flush=True)
    print(f'Added {count} building solids')


def check_surface(folder, cells):
    """Intersect the actual output triangles with the GPX at most 5 m apart."""
    heights = runpy.run_path(str(Path(__file__).with_name('rsve-heights.py')))
    index = defaultdict(list)
    for i, tile in enumerate(json.loads((folder / 'manifest.json').read_bytes())['tiles']):
        u, v = heights['PHOTO']['project'](tile['longitude'], tile['latitude'])
        key = int(u // 2), int(v // 2)
        index[key].append((folder / f'{i}.mesh', tile['altitude']))
    paths = sorted((ROOT / 'Resources' / 'RSVE' / 'Tracks').glob('*.gpx'))
    samples = heights['course_samples'](paths, set(map(tuple, cells)))
    misses = []
    for key, points in samples.items():
        faces = np.concatenate([heights['triangles'](key, *pair) for pair in index[key]])
        x0, y0 = faces[:, :, :2].min(axis=1).T
        x1, y1 = faces[:, :, :2].max(axis=1).T
        for cell, x, y in points:
            ids = np.flatnonzero((x0 <= x) & (x <= x1) & (y0 <= y) & (y <= y1))
            if not np.isfinite(heights['interpolate'](faces, ids, x, y)).any():
                misses.append(cell)
    if misses or not samples:
        raise ValueError(f'Check survey coverage: {len(misses)} missed samples, cells {sorted(set(misses))[:16]}')
    print(f'{sum(map(len, samples.values()))} GPX samples on a surface across {len(paths)} courses')


def combine(survey, sources, gaps, scans, folder):
    # The app pages one active pack at a time. Keep both sides of the border
    # resident by appending both in a single manifest. Copy only local outputs.
    tiles = []
    for source in sources:
        manifest = json.loads((source / 'manifest.json').read_bytes())
        if manifest['version'] != 1 or not 1 <= len(manifest['tiles']) <= 8192:
            raise ValueError('Invalid photo pack')
        for i, origin in enumerate(manifest['tiles']):
            for suffix in ('mesh', 'jpg'):
                path = source / f'{i}.{suffix}'
                if path.is_symlink() or not path.is_file() or path.stat().st_size > 16 * 1024**2:
                    raise ValueError('Invalid tile file')
                shutil.copyfile(path, folder / f'{len(tiles)}.{suffix}')
            tiles.append(origin)
    add_models(survey, gaps, folder, tiles, scans)
    finish_pack(folder, tiles)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('stage', choices=['fetch', 'index', 'canopy', 'regional', 'combine', 'details'])
    parser.add_argument('--work', type=Path, default=ROOT / '.build' / 'survey')
    parser.add_argument('--coverage', type=Path, required=True)
    cache = Path.home() / '.cache' / 'openballern'
    parser.add_argument('--ortho', type=Path, default=cache / 'rsve-ortho')
    parser.add_argument('--heights', type=Path, default=cache / 'rsve-heights')
    parser.add_argument('--hamburg', type=Path)
    parser.add_argument('--gaps', type=Path)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    report = json.loads(args.coverage.read_bytes())
    if report['zoom'] != 18 or not report['requested'] or len(report['requested']) > 25000:
        parser.error('Expected an RSVE zoom-18 coverage report')
    expected, _ = runpy.run_path(str(Path(__file__).with_name('photo-map.py')))['courses'](
        sorted((ROOT / 'Resources' / 'RSVE' / 'Tracks').glob('*.gpx')), report['radius'], True)
    covered = set(map(tuple, report['covered']))
    missing = set(map(tuple, report['missing']))
    if expected != set(map(tuple, report['requested'])) or covered & missing or covered | missing != expected:
        parser.error('Recreate the coverage report for the five bundled courses')
    survey = Survey(args.ortho, args.work / 'chm', args.work / 'solids')
    cells = report['requested']
    if args.stage == 'fetch':
        fetch(cells, args.work / 'lod')
        fetch_canopy(cells, survey.canopy)
        return
    if args.stage == 'index':
        partition(cells, args.work / 'lod', survey.solids)
        return
    if args.stage == 'canopy':
        import rasterio
        with rasterio.Env(GDAL_CACHEMAX=128*1024*1024, GDAL_NUM_THREADS='1'):
            survey.prepare(cells)
        return
    import cv2
    cv2.setNumThreads(1)
    if args.stage != 'combine' and not survey.solids.is_dir():
        parser.error('Index buildings first')
    if args.stage in ('combine', 'details'):
        for x, y in groups(report['covered']):
            if not (args.heights / f'{x}-{y}.npy').is_file():
                parser.error('Generate Hamburg height tiles first')
    regional = args.work / 'regional'
    output = regional if args.stage == 'regional' else args.output
    if not output or output.exists() or output.is_symlink():
        parser.error('Choose an unused output path')
    output.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        folder = Path(temp)
        if args.stage == 'regional':
            tiles = []
            add_models(survey, report['missing'], folder, tiles)
            finish_pack(folder, tiles)
        elif args.stage == 'details':
            details(survey, cells, args.heights, folder)
        else:
            if not args.hamburg or not args.gaps:
                parser.error('Supply --hamburg and --gaps')
            combine(survey, [args.hamburg, regional], json.loads(args.gaps.read_bytes()), args.heights, folder)
            check_surface(folder, cells)
        folder.rename(output)


if __name__ == '__main__':
    main()
