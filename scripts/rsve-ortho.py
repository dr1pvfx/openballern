#!/usr/bin/env python3
"""Cache licensed aerial photos for the bundled RSVE routes, outside the app."""
import argparse
from collections import Counter
import json
import math
import os
from pathlib import Path
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
CACHE = Path.home() / '.cache' / 'openballern' / 'rsve-ortho'
SIZE = 2048
N = 2 ** 15
R = 6378137
LIMIT = 16 * 1024 * 1024
AGENT = 'openballern-rsve-ortho/1.0 (+https://github.com/dr1pvfx/openballern)'
SERVICES = {
    'SH': ('https://service.gdi-sh.de/WMS_SH_DOP20col_OpenGBD', 'sh_dop20_rgb'),
    'HH': ('https://geodienste.hamburg.de/wms_dop_zeitreihe_belaubt', 'dop_zeitreihe_belaubt'),
    'NI': ('https://opendata.lgln.niedersachsen.de/doorman/noauth/dop_wms', 'ni_dop20'),
}


def xyz(lat, lon):
    return N * (lon + 180) / 360, N * (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2


def latitude(y):
    return math.degrees(math.atan(math.sinh(math.pi * (1 - 2 * y / N))))


def plan(tracks, radius, *, detail=False):
    if not 0 <= radius <= 500:
        raise ValueError('Choose a corridor radius between 0 and 500 metres')
    cells = {}
    for path in tracks:
        if path.stat().st_size > 16 * 1024 * 1024:
            raise ValueError(f'GPX exceeds 16 MiB in {path.name}')
        found = False
        for segment in ET.parse(path).iterfind('.//{*}trkseg'):
            previous = None
            for point in segment.findall('{*}trkpt'):
                lat, lon = float(point.get('lat', 'nan')), float(point.get('lon', 'nan'))
                if not 53.3 <= lat <= 54 or not 9.6 <= lon <= 10.4:
                    raise ValueError(f'Outside the RSVE area in {path.name}')
                found = True
                end = xyz(lat, lon)
                for cell in corridor(previous or end, end, radius, detail=detail):
                    cells.setdefault(cell, set()).add(path.stem)
                previous = end
        if not found:
            raise ValueError(f'No GPX track points in {path.name}')
    limit = 25000 if detail else 1000
    if not 1 <= len(cells) <= limit:
        raise ValueError(f'Expected between 1 and {limit} tiles for the bundled courses')
    return cells


def corridor(start, end, radius, *, detail=False):
    # Sample every half of a zoom-18 cell and pad by whole cells.
    stride = 1 if detail else 8
    x0, y0 = start
    x1, y1 = end
    steps = max(1, math.ceil(16 * math.hypot(x1-x0, y1-y0)))
    pad = math.ceil(radius / 90)
    for i in range(1, steps+1):
        u = int(8 * (x0 + (x1-x0)*i/steps))
        v = int(8 * (y0 + (y1-y0)*i/steps))
        for y in range((v-pad)//stride, (v+pad)//stride + 1):
            for x in range((u-pad)//stride, (u+pad)//stride + 1):
                yield x, y


def check_coverage(path, cells):
    if path.stat().st_size > 8 * 1024 * 1024:
        raise ValueError('Coverage report exceeds 8 MiB')
    report = json.loads(path.read_bytes())
    if not isinstance(report, dict) or report.get('zoom') != 18 or not isinstance(report.get('requested'), list):
        raise ValueError('Expected a zoom-18 coverage report')
    tiles = set()
    for pair in report['requested']:
        if not (isinstance(pair, list) and len(pair) == 2 and all(type(v) is int for v in pair)):
            raise ValueError('Expected integer zoom-18 tile pairs')
        tiles.add((pair[0] // 8, pair[1] // 8))
    if tiles != set(cells):
        raise ValueError('GPX corridor differs from the requested imagery tiles. Check --radius and GPX inputs')


def service_order(x, y):
    # These rough regions choose a first source. Fall back across a
    # state border when the preferred layer has a gap.
    lat, lon = latitude(y + .5), (x + .5)*360/N - 180
    if lat < 53.459:
        return ['NI', 'HH'] if lat < 53.427 else ['HH', 'NI']
    if lat < 53.6:
        return ['HH', 'NI', 'SH']
    if lat > 53.704 or lon < 9.91 or lon > 10.2 or (lon < 10.04 and lat > 53.657):
        return ['SH', 'HH']
    return ['HH', 'SH']


def url(key, x, y):
    endpoint, layer = SERVICES[key]
    e, d = math.pi * R, 2 * math.pi * R / N
    box = f'{x*d-e:.6f},{e-(y+1)*d:.6f},{(x+1)*d-e:.6f},{e-y*d:.6f}'
    # Use the open 2024 aerial survey. Never select the restricted 2022
    # satellite imagery or allow the service to pick a different year.
    return (f'{endpoint}?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetMap&LAYERS={layer}&STYLES='
            f'&CRS=EPSG:3857&BBOX={box}&WIDTH={SIZE}&HEIGHT={SIZE}&FORMAT=image/jpeg'
            '&BGCOLOR=0xFF00FF' + ('&TIME=2024' if key == 'HH' else ''))


def raw_path(cache, key, x, y):
    return cache / 'raw' / SERVICES[key][1] / str(x) / f'{y}.jpg'


def output_path(cache, x, y):
    return cache / '15' / str(x) / f'{y}.jpg'


def coverage(path):
    from PIL import Image

    if path.stat().st_size > LIMIT:
        raise ValueError(f'Oversize tile at {path}')
    with Image.open(path, formats=['JPEG']) as image:
        if image.size != (SIZE, SIZE) or image.mode != 'RGB':
            raise ValueError(f'Unexpected tile dimensions or mode at {path}')
        # A decoder thumbnail is sufficient to detect areas outside the
        # service. Account for JPEG quantisation of the magenta WMS fill.
        image.draft('RGB', (SIZE//8, SIZE//8))
        pixels = image.width * image.height
        if pixels > 256 ** 2:
            raise ValueError(f'Cannot decode a bounded preview of {path}')
        colours = image.getcolors(pixels)
        if len(colours) == 1:
            return 0
        missing = sum(count for count, (r, g, b) in colours if r > 210 and g < 45 and b > 210)
        return 1 - missing / pixels


def request(key, x, y, cache):
    path = raw_path(cache, key, x, y)
    if path.exists():
        try:
            return path, coverage(path)
        except (OSError, ValueError):
            pass  # Replace a damaged response only once a new one validates.
    path.parent.mkdir(parents=True, exist_ok=True)
    time.sleep(.4)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as data:
        tmp = Path(data.name)
    try:
        subprocess.run(['curl', '-q', '--fail', '--silent', '--show-error', '--max-time', '45',
                        '--max-filesize', str(LIMIT), '--retry', '2', '--retry-delay', '5',
                        '--user-agent', AGENT, '--output', str(tmp), url(key, x, y)], check=True)
        amount = coverage(tmp)
        tmp.replace(path)
        return path, amount
    finally:
        tmp.unlink(missing_ok=True)


def select(cache, x, y):
    target = output_path(cache, x, y)
    for key in service_order(x, y):
        source, fraction = request(key, x, y, cache)
        if fraction == 1:
            if target.exists() and target.samefile(source):
                return key
            target.parent.mkdir(parents=True, exist_ok=True)
            # Publish only complete JPEGs. Use one inode for both the
            # original response and its canonical tile name.
            with tempfile.TemporaryDirectory(dir=target.parent) as tmp:
                staged = Path(tmp) / 'selected.jpg'
                os.link(source, staged)
                staged.replace(target)
            return key
    raise ValueError('No single layer covers this tile')


def fetch(cells, cache):
    stats = Counter()
    failures = 0
    # Keep GPX traversal order out of the web service requests.
    for i, (x, y) in enumerate(sorted(cells), 1):
        try:
            stats[select(cache, x, y)] += 1
            failures = 0
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            print(f'{x}/{y}: {error}', flush=True)
            stats['error'] += 1
            failures += 1
            if failures >= 3:
                raise RuntimeError('Three consecutive failures. Resume later with --fetch') from error
        if i % 20 == 0:
            print(f'{i}/{len(cells)} {dict(stats)}', flush=True)
    print(dict(stats))
    if stats['error']:
        raise RuntimeError('Incomplete aerial coverage. Check the failures and rerun --fetch')


def audit_tile(cache, x, y):
    from PIL import Image, ImageChops

    path = output_path(cache, x, y)
    if coverage(path) != 1:
        raise ValueError(f'Incomplete coverage at {path}')
    # Full decoding catches truncated files and small regions of WMS
    # background that can disappear in a decoder thumbnail.
    with Image.open(path) as image:
        red, green, blue = image.split()
        mask = ImageChops.subtract(ImageChops.darker(red, blue), green)
        if mask.getextrema()[1] >= 220:
            raise ValueError(f'Check WMS background at {path}')
    for key in SERVICES:
        original = raw_path(cache, key, x, y)
        if original.exists() and path.samefile(original):
            return key
    raise ValueError(f'Unknown source at {path}')


def audit(cells, cache):
    sources = {f'{x}/{y}': audit_tile(cache, x, y) for x, y in cells}
    metadata = {'zoom': 15, 'pixels': SIZE, 'tiles': sources}
    with tempfile.NamedTemporaryFile(dir=cache, mode='w', delete=False) as data:
        json.dump(metadata, data, indent=2, sort_keys=True)
        data.write('\n')
    Path(data.name).replace(cache/'sources.json')
    print(f'Checked {len(sources)} complete RGB tiles', dict(Counter(sources.values())))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cache', type=Path, default=CACHE)
    parser.add_argument('--radius', type=int, default=270, help='metres around the route, default 270')
    parser.add_argument('--coverage', type=Path, help='verify the plan against a zoom-18 coverage JSON')
    action = parser.add_mutually_exclusive_group()
    action.add_argument('--fetch', action='store_true', help='download missing imagery serially')
    action.add_argument('--audit', action='store_true', help='fully decode tiles locally and write sources.json')
    args = parser.parse_args()
    tracks = sorted((ROOT / 'Resources/RSVE/Tracks').glob('*.gpx'))
    try:
        cells = plan(tracks, args.radius)
        if args.coverage:
            check_coverage(args.coverage, cells)
        print(f'{len(cells)} unique tiles', dict(Counter(name for names in cells.values() for name in names)), flush=True)
        if args.fetch:
            fetch(cells, args.cache)
        elif args.audit:
            audit(cells, args.cache)
    except (ET.ParseError, OSError, ValueError, RuntimeError) as error:
        parser.exit(1, f'{error}\n')


if __name__ == '__main__':
    main()
