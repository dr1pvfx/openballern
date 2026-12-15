"""Rank scenery by estimated rider-km on counted road segments, offline."""

from collections import Counter
import json
import math

from .prepare import project

WIDTH = 16384


def split_edge(a, b):
    """Clip a short Mercator edge at every tile boundary, measuring each piece locally."""
    x, y = a
    dx = math.remainder(b[0] - x, WIDTH)
    dy = b[1] - y
    length = math.hypot(dx, dy)
    if not length:
        return
    cuts = {0.0, 1.0}
    for start, delta in ((x, dx), (y, dy)):
        lo, hi = sorted((start, start + delta))
        for boundary in range(math.floor(lo) + 1, math.ceil(hi)):
            cuts.add((boundary - start) / delta)
    previous = 0.0
    for end in sorted(cuts):
        if end <= previous:
            continue
        mid = (previous + end) / 2
        v = y + mid * dy
        cell = math.floor(x + mid * dx) % WIDTH, math.floor(v)
        km_per_tile = 40075.016686 / WIDTH / math.cosh(math.pi * (1 - 2 * v / WIDTH))
        yield cell, length * (end - previous) * km_per_tile
        previous = end


def point(coords):
    if not isinstance(coords, list) or len(coords) < 2:
        raise ValueError("Expected longitude, latitude")
    lon, lat = coords[:2]
    if (any(type(n) not in (int, float) for n in (lon, lat)) or
            not -180 <= lon <= 180 or not -85.051128 <= lat <= 85.051128):
        raise ValueError("Expected WGS84 positions within the Mercator grid")
    return project(lon, lat)


def read(path, field):
    """Use one regional FeatureCollection with a single period and count definition."""
    data = json.loads(path.read_bytes())
    if data.get("type") != "FeatureCollection" or not isinstance(data.get("features"), list):
        raise ValueError("Expected a GeoJSON FeatureCollection")
    scores = Counter()
    seen = set()
    for feature in data["features"]:
        if "id" in feature:
            if feature["id"] in seen:
                raise ValueError("Duplicate traffic feature ID")
            seen.add(feature["id"])
        count = feature["properties"].get(field)
        if type(count) is not int or not 0 <= count < 2**63:
            raise ValueError("Expected nonnegative integer traffic counts")
        geom = feature["geometry"]
        if geom["type"] not in ("LineString", "MultiLineString"):
            raise ValueError("Expected counted lines")
        lines = geom["coordinates"] if geom["type"] == "MultiLineString" else [geom["coordinates"]]
        for line in lines:
            if len(line) < 2:
                raise ValueError("Incomplete traffic line")
            start = point(line[0])
            for coords in line[1:]:
                stop = point(coords)
                if count:
                    for cell, km in split_edge(start, stop):
                        scores[cell] += km * count
                start = stop
    if not scores:
        raise ValueError("No positive traffic on the supplied lines")
    return scores, len(data["features"])
