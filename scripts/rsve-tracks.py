#!/usr/bin/env python3
"""Build stripped, offline club courses from the six authorized RSVE rides."""
import argparse
from functools import lru_cache
from io import BytesIO
import math
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

from PIL import Image

TRACKS = Path(__file__).resolve().parents[1] / "Resources" / "RSVE" / "Tracks"


@lru_cache(maxsize=64)
def tile(x, y):
    url = f'https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/{x}/{y}.png'
    data = subprocess.check_output(['curl', '-fsS', '--max-time', '20', '--retry', '3', url])
    with Image.open(BytesIO(data), formats=['PNG']) as image:
        if image.size != (256, 256):
            raise ValueError('Unexpected elevation tile size')
        return image.convert('RGB')


def elevation(lat, lon):
    """Match the live Mapzen Terrain Tiles pixel-centre interpolation at z12."""
    size = 256 * 4096
    u = size * (lon + 180) / 360 - 0.5
    v = size * (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) / 2 - 0.5
    x, y = math.floor(u), math.floor(v)
    dx, dy = u-x, v-y

    def pixel(i, j):
        r, g, b = tile(i//256, j//256).getpixel((i % 256, j % 256))
        return 256*r + g + b/256 - 32768

    def row(j):
        return pixel(x, j)*(1-dx) + pixel(x+1, j)*dx

    h = row(y)*(1-dy) + row(y+1)*dy
    if not -50 < h < 300:
        raise ValueError('Unexpected terrain height')
    return h


def points(path, segments=None):
    """Only carry geographic fields across from the original GPX."""
    source = ET.parse(path)
    ns = source.getroot().tag.removesuffix('gpx')
    result = []
    parts = source.findall(f'{ns}trk/{ns}trkseg')
    for segment in parts if segments is None else [parts[n] for n in segments]:
        fixes = []
        for point in segment.findall(f'{ns}trkpt'):
            lat, lon = (float(point.attrib[k]) for k in ('lat', 'lon'))
            ele = point.findtext(f'{ns}ele')
            height = float(ele) if ele is not None else None
            if not (53 < lat < 54 and 9 < lon < 11 and (height is None or -50 < height < 300)):
                raise ValueError('Unexpected fix outside the Hamburg area')
            fixes.append((lat, lon, height))
        if not fixes:
            continue
        if result:
            # Join only reviewed breaks at the same spacing as nearby
            # recorded points. Never bridge distant sections.
            a, b = result[-1], fixes[0]
            if math.hypot((a[0]-b[0])*111320, (a[1]-b[1])*67000) > 160:
                raise ValueError('Discontinuous course – use the full planned route')
        result.extend(fixes)
    if len(result) < 2:
        raise ValueError('No track in source GPX')
    return result


def write_course(name, fixes):
    lines = ['<?xml version="1.0" encoding="UTF-8"?>',
             '<gpx version="1.1" creator="openballern" xmlns="http://www.topografix.com/GPX/1/1">',
             '<trk><trkseg>']
    for lat, lon, height in fixes:
        if height is None:
            height = elevation(lat, lon)
        lines.append(f'<trkpt lat="{lat:.7f}" lon="{lon:.7f}"><ele>{height:.3f}</ele></trkpt>')
    lines.append('</trkseg></trk></gpx>')
    (TRACKS / f'{name}.gpx').write_text('\n'.join(lines)+'\n', encoding='utf8')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='Directory of reviewed exports named YYYY-MM-DD.gpx')
    folder = parser.parse_args().source

    def read(date, segments=None):
        return points(folder / f'2026-{date}.gpx', segments)

    northern = read('11-28')
    if northern != read('11-22'):
        raise ValueError('Hausrunde plans differ. Review and retain distinct routes.')
    TRACKS.mkdir(parents=True, exist_ok=True)
    write_course('Hausrunde', northern)
    write_course('Deichrundfahrt', read('11-15'))
    # Exclude two disconnected fragments, 9 m and 175 m long, in the
    # December recording. The plan follows an entirely different course.
    write_course('Nikolausfahrt', read('12-06', [0, 2, 3]))
    write_course('Sonntagsrunde50', read('11-08'))
    write_course('Sonntagsrunde100', read('10-17'))


if __name__ == '__main__':
    main()
