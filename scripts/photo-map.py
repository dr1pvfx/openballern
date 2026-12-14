#!/usr/bin/env python3
"""Build a local photo pack from Hamburg's 2022 reduced-resolution 3D Mesh."""
import argparse
from collections import defaultdict
import hashlib
import io
import json
import math
from pathlib import Path
import re
import struct
import tempfile
import time
import xml.etree.ElementTree as ET
import zipfile
import zlib


URL = ('https://www.daten-hamburg.de/opendata/fernerkundung_hoehenmodelle/'
       '3d-mesh/3D-Mesh_HH_2022.zip')
CREDIT = ('Freie und Hansestadt Hamburg, Landesbetrieb Geoinformation und Vermessung (LGV) · '
          '3D-Mesh Hamburg 2022 (cropped, geometry processed, textures repacked) · '
          'https://www.govdata.de/suche/daten/oberflachenmodelle-hamburg-3d-mesh · '
          'dl-de/by-2-0 https://www.govdata.de/dl-de/by-2-0')
ROOT = '3Dtiles_reduziert-aufgeloest/tileset_reduziert-aufgeloest.json'
GRID = 1 << 18
MAX_CELLS = 8192
MAX_SEARCH_CELLS = 65536
MIB = 1024 * 1024


def project(lon, lat):
    return ((lon + 180) * GRID / 360,
            (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) * GRID / 2)


def route_edges(path, partial):
    """Project independent GPX segments. A single point becomes a zero-length edge."""
    if path.stat().st_size > 16 * MIB:
        raise ValueError('Use a GPX of at most 16 MiB')
    doc = ET.parse(path)
    for segment in doc.findall('.//{*}trkseg') + doc.findall('.//{*}rte'):
        previous = None
        for pt in segment:
            if pt.tag.split('}')[-1] not in ('trkpt', 'rtept'):
                continue
            lon, lat = float(pt.attrib['lon']), float(pt.attrib['lat'])
            if not (-180 <= lon < 180 and -85.051128 <= lat <= 85.051128):
                raise ValueError('Invalid GPX coordinates for Web Mercator')
            if not partial and not (9.5 <= lon <= 10.5 and 53.3 <= lat <= 53.8):
                raise ValueError('Use a course inside Hamburg or specify --allow-partial')
            current = project(lon, lat)
            yield previous or current, current
            previous = current


def cells_from_gpx(path, radius, partial=False):
    """Sample each separate track segment at most half a z18 cell apart."""
    if not 0 <= radius <= 1000:
        raise ValueError('Use a radius of 0–1000 metres')
    limit = MAX_SEARCH_CELLS if partial else MAX_CELLS
    centres = set()
    for (a, b), (x, y) in route_edges(path, partial):
        steps = max(1, math.ceil(2 * math.hypot(x - a, y - b)))
        if steps > 3 * limit:
            raise ValueError('Use a shorter course')
        for i in range(1, steps + 1):
            centres.add((int(a + (x - a) * i / steps), int(b + (y - b) * i / steps)))
        if len(centres) > limit:
            raise ValueError('Use a shorter course')
    if not centres:
        raise ValueError('The GPX needs track or route points')
    # A zoom-18 cell spans just over 90 m here. Pad to whole cells.
    extent = math.ceil(radius / 90)
    cells = set()
    for x, y in centres:
        cells.update((i, j) for i in range(x - extent, x + extent + 1)
                     for j in range(y - extent, y + extent + 1) if 0 <= i < GRID and 0 <= j < GRID)
        if len(cells) > limit:
            raise ValueError('Use a shorter course or smaller radius')
    return cells, centres


def courses(paths, radius, partial):
    """Union each GPX separately to avoid connecting the end of one to the next."""
    if sum(path.stat().st_size for path in paths) > 16 * MIB:
        raise ValueError('Combined GPX input must be at most 16 MiB')
    cells, centres = set(), set()
    for path in paths:
        area, route = cells_from_gpx(path, radius, partial)
        cells.update(area)
        centres.update(route)
        if len(cells) > (MAX_SEARCH_CELLS if partial else MAX_CELLS):
            raise ValueError('Use fewer courses or a smaller radius')
    return cells, centres


def coverage(cells, centres, entries, partial, radius):
    """Report source mesh availability before writing any requested pack."""
    found = set(entries)
    if not partial and centres - found:
        raise ValueError('Course leaves the published survey. Use --allow-partial to omit gaps.')
    if len(found) > MAX_CELLS:
        raise ValueError('More than 8192 source cells. Use fewer courses or a smaller radius.')
    return dict(zoom=18, radius=radius, requested=sorted(cells), covered=sorted(found),
                missing=sorted(cells - found), centres=sorted(centres))


def cells_from_tiles(path):
    if path.stat().st_size > MIB:
        raise ValueError('Use a smaller area file')
    areas = json.loads(path.read_bytes())
    if not isinstance(areas, list) or not 1 <= len(areas) <= MAX_CELLS // 256:
        raise ValueError('Use 1–32 zoom-14 tile pairs')
    cells = set()
    for pair in areas:
        if not (isinstance(pair, list) and len(pair) == 2 and
                all(type(c) is int and 0 <= c < 16384 for c in pair)):
            raise ValueError('Expected [[x,y], ...] integer zoom-14 tiles')
        x, y = pair
        cells.update((16 * x + i, 16 * y + j) for i in range(16) for j in range(16))
    return cells


class Source:
    """Only fetch bounded byte ranges. Pin a run and its cache to the same ETag."""

    def __init__(self, session, cache):
        self.session = session
        self.ready = 0
        self.etag = None
        self.request(0, 1)
        self.cache = cache / hashlib.sha256((URL + self.etag).encode()).hexdigest()
        self.cache.mkdir(parents=True, exist_ok=True)

    def request(self, start, size):
        import requests
        if not (0 <= start and 0 < size <= 8 * MIB):
            raise ValueError('Invalid ZIP range')
        headers = {'Range': f'bytes={start}-{start + size - 1}', 'Accept-Encoding': 'identity'}
        if self.etag:
            headers['If-Match'] = self.etag
        for attempt in range(4):
            time.sleep(max(0, self.ready - time.monotonic()))
            self.ready = time.monotonic() + 1.1
            try:
                with self.session.get(URL, headers=headers, stream=True, timeout=(10, 30)) as response:
                    if response.status_code == 429:
                        delay = response.headers.get('Retry-After', '')
                        if not delay.isdigit():
                            delay = 60 * (attempt + 1)
                        self.ready = time.monotonic() + int(delay)
                    response.raise_for_status()
                    span = response.headers.get('Content-Range', '')
                    tag = response.headers.get('ETag')
                    prefix = f'bytes {start}-{start + size - 1}/'
                    if (response.status_code != 206 or not span.startswith(prefix) or not tag
                            or response.headers.get('Content-Encoding', 'identity') != 'identity'
                            or int(response.headers.get('Content-Length', -1)) != size):
                        raise ValueError('Server did not return the exact partial ZIP range')
                    length = int(span[len(prefix):])
                    if self.etag and (self.etag != tag or self.length != length):
                        raise ValueError('Archive changed during download. Please retry.')
                    self.etag, self.length = tag, length
                    data = response.content
                    if len(data) == size:
                        return data
            except requests.RequestException:
                if attempt == 3:
                    raise
            time.sleep(2 ** attempt)
        raise ValueError('Incomplete ZIP range')

    def read(self, start, size):
        if not (0 <= start and 0 < size <= 8 * MIB and start + size <= self.length):
            raise ValueError('Invalid ZIP range')
        path = self.cache / f'{start}-{size}'
        if path.is_file() and path.stat().st_size == size:
            return path.read_bytes()
        data = self.request(start, size)
        self.store(start, data)
        return data

    def store(self, start, data):
        path = self.cache / f'{start}-{len(data)}'
        with tempfile.NamedTemporaryFile(dir=self.cache, delete=False) as temp:
            temp.write(data)
        Path(temp.name).replace(path)


class Archive(io.RawIOBase):
    """Seekable slice of the city's ZIP64 archive or a stored nested ZIP."""

    def __init__(self, source, start=0, size=None):
        self.source = source
        self.start = start
        self.size = size or source.length
        self.pos = 0
        self.window = b''
        self.offset = 0
        self.zip = zipfile.ZipFile(self)
        offsets = sorted(i.header_offset for i in self.zip.infolist())
        self.ends = dict(zip(offsets, offsets[1:] + [self.zip.start_dir]))

    def seekable(self):
        return True

    def seek(self, offset, whence=0):
        self.pos = (0, self.pos, self.size)[whence] + offset
        if self.pos < 0:
            raise OSError('Invalid ZIP offset')
        return self.pos

    def tell(self):
        return self.pos

    def read(self, size=-1):
        left = self.pos
        right = self.size if size < 0 else min(self.size, left + size)
        if right <= left:
            return b''
        self.pos = right
        if self.offset <= left and right <= self.offset + len(self.window):
            return self.window[left - self.offset:right - self.offset]
        return self.source.read(self.start + left, right - left)

    def nested(self, name):
        info = self.zip.getinfo(name)
        if info.compress_type != zipfile.ZIP_STORED:
            raise ValueError('Nested ZIP must be stored uncompressed')
        address = self.start + info.header_offset
        head = self.source.read(address, 30)
        if head[:4] != b'PK\x03\x04':
            raise ValueError('Invalid nested ZIP header')
        filename, extra = struct.unpack_from('<HH', head, 26)
        return Archive(self.source, address + 30 + filename + extra, info.file_size)

    def member(self, info):
        # Prime the whole member in one request. zipfile checks header, DEFLATE and CRC.
        if info.file_size > 8 * MIB:
            raise ValueError('Unexpectedly large tile')
        self.offset = info.header_offset
        size = self.ends[self.offset] - self.offset
        start = self.start + self.offset
        self.window = self.source.read(start, size)
        try:
            return self.zip.read(info)
        except (zipfile.BadZipFile, zlib.error):
            # Repair a corrupt cached member without discarding the other tiles.
            self.window = self.source.request(start, size)
            result = self.zip.read(info)
            self.source.store(start, self.window)
            return result


def select(source, cells):
    city = Archive(source)
    root = json.loads(city.member(city.zip.getinfo(ROOT)))['root']
    entries = defaultdict(list)
    for tile in root['children']:
        west, south, east, north, *_ = tile['boundingVolume']['region']
        x0, y0 = project(math.degrees(west), math.degrees(north))
        x1, y1 = project(math.degrees(east), math.degrees(south))
        if not any(x0 - 1 <= x <= x1 and y0 - 1 <= y <= y1 for x, y in cells):
            continue
        uri = tile['content']['uri']
        archive = city.nested(ROOT.rsplit('/', 1)[0] + '/' + uri.removesuffix('/tileset.json') + '.zip')
        # The 2022 mesh uses Web Mercator z18 filenames for the finest 3D Tiles.
        # At district boundaries one cell can have fragments in two or more ZIPs.
        for info in archive.zip.infolist():
            match = re.search(r'/18-(\d+)-(\d+)\.b3dm$', info.filename)
            if match:
                key = tuple(map(int, match.groups()))
                if key in cells:
                    entries[key].append((archive, info))
    if not entries:
        raise ValueError('No published Hamburg mesh intersects these tiles')
    return entries


def fetch(source, entries):
    # Coalesce neighbouring byte ranges to respect the municipal request limit.
    # Cache only selected ZIP members, including their local headers and CRCs.
    spans = []
    for group in entries.values():
        for archive, info in group:
            start = archive.start + info.header_offset
            end = archive.start + archive.ends[info.header_offset]
            path = source.cache / f'{start}-{end - start}'
            if not path.is_file() or path.stat().st_size != end - start:
                spans.append((start, end))
    chunks = []
    for start, end in sorted(spans):
        if (not chunks or start - chunks[-1][-1][1] > 768 * 1024
                or end - chunks[-1][0][0] > 8 * MIB):
            chunks.append([])
        chunks[-1].append((start, end))
    total = sum(chunk[-1][1] - chunk[0][0] for chunk in chunks)
    print(f'{len(spans)} meshes to fetch in {len(chunks)} ranges ({total / MIB:.1f} MiB)', flush=True)
    for i, chunk in enumerate(chunks, 1):
        first = chunk[0][0]
        data = source.request(first, chunk[-1][1] - first)
        for start, end in chunk:
            source.store(start, data[start - first:end - first])
        if i % 10 == 0 or i == len(chunks):
            print(f'Cached {i}/{len(chunks)} ranges', flush=True)


def frame(x, y):
    """WGS84 Earth-centred coordinates to east, north, up at a z18 grid corner."""
    import numpy as np
    lon = (x / GRID - .5) * 2 * math.pi
    lat = math.atan(math.sinh(math.pi * (1 - 2 * y / GRID)))
    slon, clon, slat, clat = math.sin(lon), math.cos(lon), math.sin(lat), math.cos(lat)
    e2 = 0.0066943799901413165
    n = 6378137 / math.sqrt(1 - e2 * slat * slat)
    # This particular mesh encodes local sea-level heights directly as the
    # ellipsoidal height in its ECEF coordinates. Do not subtract a geoid twice.
    origin = np.array([n * clat * clon, n * clat * slon, n * (1 - e2) * slat])
    rotation = np.array([[-slon, clon, 0],
                         [-slat * clon, -slat * slon, clat],
                         [clat * clon, clat * slon, slat]])
    return dict(latitude=math.degrees(lat), longitude=math.degrees(lon), altitude=0), origin, rotation


def decode(data, origin, rotation):
    """Read Hamburg's single-primitive, unlit b3dm/glTF 2.0 profile."""
    import numpy as np
    from PIL import Image
    magic, version, length, features, fb, batch, bb = struct.unpack_from('<4s6I', data)
    if (magic, version, length) != (b'b3dm', 1, len(data)):
        raise ValueError('Invalid b3dm')
    centre = np.asarray(json.loads(data[28:28 + features])['RTC_CENTER'], dtype=np.float64)
    glb = memoryview(data)[28 + features + fb + batch + bb:]
    magic, version, length, size, kind = struct.unpack_from('<4s3I4s', glb)
    if (magic, version, length, kind) != (b'glTF', 2, len(glb), b'JSON'):
        raise ValueError('Expected embedded GLB 2.0')
    doc = json.loads(bytes(glb[20:20 + size]))
    size2, kind2 = struct.unpack_from('<I4s', glb, 20 + size)
    binary = glb[28 + size:]
    if kind2 != b'BIN\0' or size2 != len(binary):
        raise ValueError('Invalid GLB binary chunk')

    def view(index):
        v = doc['bufferViews'][index]
        offset = v.get('byteOffset', 0)
        if v['buffer'] != 0 or 'byteStride' in v or offset < 0:
            raise ValueError('Unexpected GLB buffer view')
        return binary[offset:offset + v['byteLength']]

    def array(index, kind, channels):
        a = doc['accessors'][index]
        dtype = {5121: 'u1', 5123: '<u2', 5125: '<u4', 5126: '<f4'}[a['componentType']]
        if (a['type'] != kind or (dtype == '<f4') != (channels > 1)
                or not 1 <= a['count'] <= 1500000):
            raise ValueError('Unexpected GLB accessor')
        return np.frombuffer(view(a['bufferView']), dtype=dtype, count=a['count'] * channels,
                             offset=a.get('byteOffset', 0)).reshape(-1, channels)

    # The source root converts Z-up ECEF offsets into glTF Y-up, cancelled
    # exactly by the 3D Tiles Y-up to Z-up rotation when reading the vertices.
    to_y_up = [1, 0, 0, 0, 0, 0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1]
    if (len(doc['nodes']) != 2 or doc['nodes'][1].get('matrix') != to_y_up
            or doc['nodes'][0].get('mesh') != 0 or len(doc['meshes']) != 1
            or len(doc['meshes'][0]['primitives']) != 1 or len(doc['images']) != 1):
        raise ValueError('Unsupported Hamburg mesh layout')
    primitive = doc['meshes'][0]['primitives'][0]
    if primitive.get('mode', 4) != 4:
        raise ValueError('Expected indexed triangles')
    attributes = primitive['attributes']
    offsets = array(attributes['POSITION'], 'VEC3', 3)
    uv = array(attributes['TEXCOORD_0'], 'VEC2', 2)
    indices = array(primitive['indices'], 'SCALAR', 1).reshape(-1, 3).astype('<u4')
    xyz = ((offsets + (centre - origin)) @ rotation.T).astype('<f4')
    if (not np.isfinite(xyz).all() or np.any(np.abs(xyz) > [600, 600, 1000])
            or not np.isfinite(uv).all() or len(uv) != len(xyz)
            or np.min(uv) < 0 or np.max(uv) > 1 or indices.max() >= len(xyz)):
        raise ValueError('Invalid vertex data or tile position')
    a, b, c = xyz[indices].transpose(1, 0, 2)
    indices = indices[np.any(np.cross(b - a, c - a) != 0, axis=1)]
    image = Image.open(io.BytesIO(view(doc['images'][0]['bufferView'])), formats=['JPEG'])
    if max(image.size) > 2048:
        raise ValueError('Unexpectedly large source texture')
    return xyz, uv, indices, image.convert('RGB')


def remove_fragments(vertices, triangles):
    """Discard tiny disconnected scan islands while retaining the largest surface."""
    import numpy as np
    # Weld only in the connectivity graph. Keeping the original vertices in the
    # exported mesh preserves discontinuous UVs across texture seams.
    xyz = vertices[:, :3]
    snapped = np.rint(xyz * 1000).astype(np.int32)
    positions, welded = np.unique(snapped, axis=0, return_inverse=True)
    faces = welded.ravel()[triangles]
    parents = list(range(len(positions)))

    def root(index):
        while parents[index] != index:
            parents[index] = parents[parents[index]]
            index = parents[index]
        return index

    for a, b, c in faces.tolist():
        first = root(a)
        parents[root(b)] = first
        parents[root(c)] = first
    groups = np.array([root(i) for i in faces[:, 0].tolist()])
    a, b, c = xyz[triangles].transpose(1, 0, 2)
    areas = np.linalg.norm(np.cross(b - a, c - a), axis=1) * .5
    totals = np.bincount(groups, weights=areas)
    keep = (np.bincount(groups) > 16) | (totals >= 160)
    keep[totals.argmax()] = True
    kept = triangles[keep[groups]]
    used, remapped = np.unique(kept, return_inverse=True)
    return vertices[used], remapped.reshape(-1, 3).astype('<u4')


def pack(parts, folder, index, keep_fragments):
    """Combine small neighbouring meshes into one atlas without rescaling UV islands."""
    import numpy as np
    from PIL import Image
    layout = []
    x = y = height = width = 0
    for xyz, uv, faces, image in sorted(parts, key=lambda p: (-p[3].height, -p[3].width)):
        if x + image.width > 2048:
            y, x = height, 0
        layout.append((x, y, xyz, uv, faces, image))
        x += image.width
        width, height = max(width, x), max(height, y + image.height)
    if height > 4096:
        raise ValueError('Atlas exceeds 4096 pixels')
    atlas = Image.new('RGB', (width, height))
    vertices, triangles = [], []
    count = 0
    for x, y, xyz, uv, faces, image in layout:
        atlas.paste(image, (x, y))
        mapped = (uv * image.size + (x, y)) / atlas.size
        vertices.append(np.column_stack((xyz, mapped)))
        triangles.append(faces + count)
        count += len(xyz)
    vertices = np.concatenate(vertices).astype('<f4')
    triangles = np.concatenate(triangles).astype('<u4')
    if not (1 <= len(vertices) <= 350000 and 1 <= len(triangles) <= 500000):
        raise ValueError('Invalid mesh size')
    if not keep_fragments:
        vertices, triangles = remove_fragments(vertices, triangles)
    mesh = folder / f'{index}.mesh'
    jpeg = folder / f'{index}.jpg'
    with mesh.open('wb') as out:
        out.write(struct.pack('<II', len(vertices), len(triangles)))
        out.write(vertices.tobytes())
        out.write(triangles.tobytes())
    atlas.save(jpeg, quality=95, subsampling=0)
    if jpeg.stat().st_size > 16 * MIB:
        raise ValueError('Oversize texture')
    return mesh.stat().st_size + jpeg.stat().st_size


def write_pack(entries, output, name, keep_fragments=False):
    """Install only after the whole pack succeeds. Never replace user files."""
    groups = defaultdict(list)
    for (x, y), members in entries.items():
        groups[(x // 2, y // 2)].extend(members)
    tiles = []
    size = 0
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        folder = Path(temp)
        for key in sorted(groups):
            tile, origin, rotation = frame(key[0] * 2 + 1, key[1] * 2 + 1)
            parts = [decode(a.member(info), origin, rotation) for a, info in groups[key]]
            size += pack(parts, folder, len(tiles), keep_fragments)
            tiles.append(tile)
            if size > 8191 * MIB or len(tiles) > 8192:
                raise ValueError('Pack too large. Try a shorter course.')
        manifest = dict(version=1, name=name, credit=CREDIT, tiles=tiles)
        (folder / 'manifest.json').write_text(json.dumps(manifest, ensure_ascii=False), encoding='utf-8')
        if output.exists():
            raise ValueError('Choose a new output directory')
        folder.rename(output)
    print(f'Created {len(tiles)} photo tiles ({size / MIB:.1f} MiB) in {output}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--gpx', nargs='+', type=Path, help='Local GPX tracks or routes')
    source.add_argument('--tiles', type=Path, help='JSON array of [x,y] pairs at zoom 14')
    parser.add_argument('--radius', type=int, default=350, help='GPX buffer in metres (default 350)')
    parser.add_argument('--keep-fragments', action='store_true', help='Retain isolated scan fragments')
    parser.add_argument('--name', default='Hamburg 3D')
    parser.add_argument('--cache', type=Path, default=Path.home() / '.cache/openballern/photo-map')
    parser.add_argument('--output', type=Path, help='New photo pack directory')
    parser.add_argument('--allow-partial', action='store_true',
                        help='Include only surveyed portions of GPX courses that leave Hamburg')
    parser.add_argument('--coverage', type=Path, help='New local JSON file of zoom-18 cells and gaps')
    parser.add_argument('--download-only', action='store_true', help='Populate the cache without converting')
    args = parser.parse_args()
    if args.allow_partial and not args.gpx:
        parser.error('--allow-partial applies to GPX input')
    if args.output and args.download_only:
        parser.error('Omit --output for a download-only run')
    if not args.output and not args.download_only:
        parser.error('--output is required for conversion')
    if args.coverage and (args.coverage.exists() or args.coverage.is_symlink()):
        parser.error('Choose a coverage filename that does not exist')
    if args.output and args.coverage and (args.output.resolve() == args.coverage.resolve()
                                         or args.output.resolve() in args.coverage.resolve().parents):
        parser.error('Keep the coverage file outside the new pack')
    if args.output and (args.output.exists() or args.output.is_symlink()):
        parser.error('Choose an output directory that does not exist')
    if not 1 <= len(args.name.strip().encode()) <= 120:
        parser.error('Choose a name of 1–120 UTF-8 bytes')
    try:
        import requests
        if not args.download_only:
            import numpy  # noqa: F401
            from PIL import Image  # noqa: F401
    except ImportError:
        parser.error('Install the dependencies with python3 -m pip install requests numpy pillow')
    try:
        if args.gpx:
            cells, centres = courses(args.gpx, args.radius, args.allow_partial)
        else:
            cells, centres = cells_from_tiles(args.tiles), set()
        with requests.Session() as session:
            print('Reading the Hamburg 3D Mesh archive index…', flush=True)
            source = Source(session, args.cache)
            entries = select(source, cells)
            report = coverage(cells, centres, entries, args.allow_partial, args.radius if args.gpx else None)
            print(f'Found {len(entries)} of {len(cells)} requested cells', flush=True)
            gaps = centres - entries.keys()
            if gaps:
                print(f'Partial course coverage. {len(gaps)} of {len(centres)} '
                      'sampled GPX cells have no survey data.', flush=True)
            if args.coverage:
                args.coverage.parent.mkdir(parents=True, exist_ok=True)
                with args.coverage.open('x', encoding='utf-8') as out:
                    json.dump(report, out, separators=(',', ':'))
            fetch(source, entries)
            if args.download_only:
                return
            print('Converting geometry and textures…', flush=True)
            write_pack(entries, args.output, args.name.strip(), args.keep_fragments)
    except (ValueError, KeyError, IndexError, OSError, requests.RequestException, ET.ParseError,
            zipfile.BadZipFile, struct.error, zlib.error) as error:
        parser.error(str(error))


if __name__ == '__main__':
    main()
