#!/usr/bin/env python3
"""Build openballern game or realistic map tiles from XYZ tile numbers or GPX tracks."""
import argparse
import base64
import functools
import json
import math
from pathlib import Path
import time
import xml.etree.ElementTree as ET
import zlib


CREDIT = ("OpenFreeMap · © OpenMapTiles · © OpenStreetMap contributors (ODbL) "
          "https://osm.org/copyright · Mapzen terrain (EU-DEM)")


def tile_list(path):
    pairs = json.loads(path.read_bytes())
    if not isinstance(pairs, list) or not pairs:
        raise ValueError("expected an array of [x,y] pairs")
    for pair in pairs:
        if not isinstance(pair, list) or len(pair) != 2 or not all(
                type(v) is int and 0 <= v < 16384 for v in pair):
            raise ValueError("invalid zoom 14 tile coordinates")
    return sorted(set(map(tuple, pairs)))


def regions(tracks):
    result = set()
    for path in tracks:
        for segment in ET.parse(path).iterfind(".//{*}trkseg"):
            previous = None
            for point in segment.iterfind("{*}trkpt"):
                lat = math.radians(float(point.get("lat")))
                lon = float(point.get("lon"))
                if not -180 <= lon <= 180 or abs(lat) > math.radians(85.051128):
                    raise ValueError("outside supported latitudes or longitudes")
                x = (lon + 180) * 16384 / 360
                y = (1 - math.asinh(math.tan(lat)) / math.pi) * 8192
                scale = 40075016.686 * math.cos(lat) / 16384
                # A 525 m collar covers live paging at 495 m between fixes.
                r = min(.499, 525 / scale)
                a, b = previous or (x, y)
                dx, dy = math.remainder(x - a, 16384), y - b
                n = max(1, math.ceil(math.hypot(dx, dy) * scale / 25))
                for i in range(1, n + 1):
                    u, v = a + dx * i / n, b + dy * i / n
                    for j in range(math.floor(v - r), math.floor(v + r) + 1):
                        for k in range(math.floor(u - r), math.floor(u + r) + 1):
                            if 0 <= j < 16384:
                                result.add((k % 16384, j))
                previous = x, y
    if not result:
        raise ValueError("no track points")
    return sorted(result)


def terrain_keys(x, y):
    return {((i // 256) % 4096, min(4095, max(0, j // 256)))
            for i in (x * 64 - 1, x * 64 + 64) for j in (y * 64 - 1, y * 64 + 64)}


class DownloadBudget:
    """Keep one explicit invocation within the same limits as Download map."""
    def __init__(self):
        self.remaining = 3000
        self.available = 50_000_000

    def get(self, session, url, limit):
        if self.remaining == 0 or self.available < limit:
            raise SystemExit("Download paused at the offline limit. Run --download again to resume from cache.")
        self.remaining -= 1
        with session.get(url, timeout=30, stream=True, allow_redirects=False) as response:
            response.raise_for_status()
            if response.status_code != 200 or int(response.headers.get("Content-Length", 0)) > limit:
                raise ValueError("unexpected map response")
            data = bytearray()
            for block in response.iter_content(chunk_size=16384):
                if len(data) + len(block) > limit:
                    raise ValueError("map response too large")
                data.extend(block)
            if not data:
                raise ValueError("empty map response")
            self.available -= max(len(data), int(response.headers.get("Content-Length", 0)))
            return data


def fetch(keys, directory):
    import requests

    directory.mkdir(parents=True, exist_ok=True)
    session = requests.Session()
    session.headers["User-Agent"] = "openballern regional map builder (+https://github.com/dr1pvfx/openballern)"
    budget = DownloadBudget()
    catalog = directory / "planet.json"
    if not catalog.exists():
        catalog.write_bytes(budget.get(session, "https://tiles.openfreemap.org/planet", 512_000))
    template = json.loads(catalog.read_bytes())["tiles"][0]
    if not template.startswith("https://tiles.openfreemap.org/planet/"):
        raise ValueError("unexpected tile host")
    terrain = sorted(set().union(*(terrain_keys(x, y) for x, y in keys)))
    urls = [(f"{x}-{y}.png", f"https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/{x}/{y}.png")
            for x, y in terrain]
    urls += [(f"{x}-{y}.pbf", template.format(z=14, x=x, y=y)) for x, y in keys]
    for i, (filename, url) in enumerate(urls):
        if (directory / filename).exists():
            continue
        if i % 20 == 0:
            print(f"Downloading {i + 1}/{len(urls)}", flush=True)
        limit = 1_000_000 if filename.endswith(".png") else 6_000_000
        (directory / filename).write_bytes(budget.get(session, url, limit))
        time.sleep(0.35)


def satellite(keys, directory):
    """Get north-up, georegistered RGB tiles for the German sample courses."""
    import requests

    directory.mkdir(parents=True, exist_ok=True)
    session = requests.Session()
    session.headers["User-Agent"] = "openballern regional map builder"
    scale = 40075016.68557849 / 16384
    for i, (x, y) in enumerate(keys):
        path = directory / f"{x}-{y}.jpg"
        if path.exists():
            continue
        if i % 20 == 0:
            print(f"Sentinel-2 {i+1}/{len(keys)}", flush=True)
        bbox = ",".join(f"{n*scale:.4f}" for n in (x-8192, 8191-y, x-8191, 8192-y))
        params = dict(SERVICE="WMS", VERSION="1.3.0", REQUEST="GetMap", LAYERS="rgb_2024",
                      STYLES="", CRS="EPSG:3857", BBOX=bbox, WIDTH=256, HEIGHT=256, FORMAT="image/jpeg")
        response = session.get("https://sgx.geodatenzentrum.de/wms_sentinel2_de", params=params, timeout=30)
        response.raise_for_status()
        if not response.content.startswith(b"\xff\xd8") or not response.content.endswith(b"\xff\xd9"):
            raise ValueError(f"Missing imagery for {x}/{y}")
        path.write_bytes(response.content)
        time.sleep(0.35)


@functools.lru_cache(maxsize=12)
def terrain(file):
    from PIL import Image
    with Image.open(file) as image:
        if image.size != (256, 256):
            raise ValueError("incorrect DEM size")
        return image.convert("RGB").load()


def heights(x, y, directory):
    tiles = {key: terrain(directory / f"{key[0]}-{key[1]}.png") for key in terrain_keys(x, y)}

    def pixel(i, j):
        j = min(1048575, max(0, j))
        r, g, b = tiles[(i // 256) % 4096, j // 256][i % 256, j % 256]
        return r * 256 + g - 32768 + b / 256

    # Each z14 tile spans 64 Terrarium pixels. Grid nodes are pixel corners.
    return [round((pixel(i-1, j-1) + pixel(i, j-1) + pixel(i-1, j) + pixel(i, j)) / 4, 2)
            for j in range(y * 64, y * 64 + 65) for i in range(x * 64, x * 64 + 65)]


def category(layer, tags):
    kind = tags.get("class")
    if layer == "transportation" and tags.get("brunnel") != "tunnel":
        if kind in ("cycleway", "path", "pedestrian", "footway"):
            return "cycleway" if "cycleway" in (kind, tags.get("subclass")) else "path"
        if kind in ("motorway", "trunk", "primary", "secondary", "tertiary", "minor",
                    "service", "track", "residential", "living_street", "unclassified"):
            return "road"
    if layer == "building" and not tags.get("hide_3d") and not tags.get("render_min_height"):
        return "building"
    if layer in ("water", "park"):
        return layer
    if layer == "waterway" and tags.get("brunnel") != "tunnel":
        return "river"
    if layer == "poi" and "tree" in (kind, tags.get("subclass")):
        return "tree"
    if layer in ("landuse", "landcover"):
        if kind in ("wood", "forest", "orchard"):
            return "forest"
        if kind in ("farm", "farmland", "vineyard"):
            return "farm"
        if kind in ("grass", "grassland", "meadow", "park", "pitch"):
            return "grass"
    return None


def objects(data):
    import mapbox_vector_tile
    return layer_objects(mapbox_vector_tile.decode(data, default_options={"y_coord_down": True}).items())


def layer_objects(layers):
    from shapely.geometry import shape
    from shapely import clip_by_rect

    def parts(geometry):
        if geometry.is_empty:
            return
        if hasattr(geometry, "geoms"):
            for part in geometry.geoms:
                yield from parts(part)
        else:
            yield geometry

    candidates = []
    for layer, content in layers:
        extent = content["extent"]
        for item in content["features"]:
            tags = item["properties"]
            kind = category(layer, tags)
            if not kind:
                continue
            geometry = shape(item["geometry"])
            expected = "Point" if kind == "tree" else (
                "LineString" if kind in ("road", "path", "cycleway", "river") else "Polygon")
            if not geometry.geom_type.endswith(expected):
                continue
            clipped = clip_by_rect(geometry, 0, 0, extent, extent)
            for part in parts(clipped):
                if part.geom_type != expected:
                    continue
                tolerance = 0.9 if kind == "building" else 2
                while True:
                    reduced = part.simplify(tolerance)
                    path = list(reduced.exterior.coords)[:-1] if expected == "Polygon" else list(reduced.coords)
                    if len(path) <= 256 or tolerance >= extent:
                        break
                    tolerance *= 2
                points = []
                for a, b in path:
                    p = [round(a / extent, 6), round(b / extent, 6)]
                    if not points or p != points[-1]:
                        points.append(p)
                if expected == "Polygon":
                    if len(points) > 1 and points[0] == points[-1]:
                        points.pop()
                    area = sum(a*d-b*c for (a, b), (c, d) in zip(points, points[1:] + points[:1]))
                    if len(points) < 3 or abs(area) <= 1e-14:
                        continue
                if len(points) > 256 or (expected == "LineString" and len(points) < 2):
                    continue
                obj = {"kind": kind, "points": points}
                if kind == "building":
                    obj["height"] = max(1, min(1000, tags.get("render_height", 3)))
                # In crowded tiles preserve roads and the largest features.
                priority = {"road": 0, "cycleway": 0, "water": 1, "river": 1, "path": 2, "tree": 4}
                candidates.append((priority.get(kind, 3), -part.length, obj))
    result, count = [], 0
    for _, _, obj in sorted(candidates, key=lambda row: row[:2]):
        if len(result) == 4000 or count + len(obj["points"]) > 32000:
            break
        result.append(obj)
        count += len(obj["points"])
    return result


def photo(directory, x, y):
    from PIL import Image
    with Image.open(directory / f"{x}-{y}.jpg") as image:
        if image.size != (256, 256) or image.format != "JPEG":
            raise ValueError(f"expected a 256x256 JPEG for {x}/{y}")
        return base64.b64encode(image.convert("RGB").tobytes()).decode("ascii")


def build(keys, directory, output, pack, credit, photos):
    output.mkdir(exist_ok=True, parents=True)
    count = 0
    for i, (x, y) in enumerate(keys):
        if i % 20 == 0:
            print(f"Building {i + 1}/{len(keys)}", flush=True)
        features = objects((directory / f"{x}-{y}.pbf").read_bytes())
        style = "realistic" if photos else "game"
        tile = dict(version=1, style=style, x=x, y=y, credit=credit,
                    heights=heights(x, y, directory), objects=features)
        if photos:
            tile["photo"] = photo(photos, x, y)
        data = json.dumps(tile, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode()
        if len(data) > 2097152:
            raise ValueError("tile exceeds 2 MiB")
        if pack:
            compressor = zlib.compressobj(9, wbits=-15)
            (output / f"{x}-{y}.map").write_bytes(compressor.compress(data) + compressor.flush())
        else:
            (output / f"{style}-{x}-{y}.json").write_bytes(data)
        count += len(features)
    print(f"{len(keys)} tiles, {count} objects")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tracks", type=Path, nargs="*")
    parser.add_argument("--tiles", type=Path, help="Local tiles.json with zoom 14 [x,y] pairs instead of GPX")
    parser.add_argument("--cache", type=Path, default=Path(".build/map-cache"))
    parser.add_argument("--download", action="store_true", help="Request public map and terrain tile IDs")
    parser.add_argument("--satellite", type=Path, help="Download German Sentinel-2 tile images to this directory")
    parser.add_argument("--output", type=Path, help="Build offline from cached data")
    parser.add_argument("--pack", action="store_true", help="Use raw deflate for bundled maps")
    parser.add_argument("--photos", type=Path, help="Build realistic JSON from north-up 256x256 x-y.jpg tiles")
    parser.add_argument("--credit", help="Combined credit for vectors, elevation and any imagery")
    args = parser.parse_args()
    if bool(args.tracks) == bool(args.tiles):
        parser.error("provide either --tiles or GPX tracks")
    if args.photos and (args.pack or not args.output):
        parser.error("--photos requires --output without --pack")
    if args.output and (args.tiles or args.photos) and not args.credit:
        parser.error("supply --credit for all sources used in this area")
    credit = args.credit if args.credit is not None else CREDIT
    if not 1 <= len(credit.encode()) <= 240 or not credit.isprintable() or credit.strip() != credit:
        parser.error("credit must be trimmed, single-line text up to 240 UTF-8 bytes")
    keys = tile_list(args.tiles) if args.tiles else regions(args.tracks)
    print(f"{len(keys)} map regions", flush=True)
    if args.download:
        fetch(keys, args.cache)
    if args.satellite:
        satellite(keys, args.satellite)
    if args.output:
        build(keys, args.cache, args.output, args.pack, credit, args.photos)


if __name__ == "__main__":
    main()
