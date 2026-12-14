"""Optional regional index for surveyed neighbourhoods. No network access."""

import json
import math
from pathlib import Path
import runpy
import zlib

ROOT = Path(__file__).resolve().parents[1]


def project(lon, lat):
    return (lon + 180) * 16384 / 360, 8192 * (1 - math.asinh(math.tan(math.radians(lat))) / math.pi)


def road(tags):
    kind = tags.get("highway")
    if tags.get("tunnel") == "yes":
        return None
    if tags.get("barrier") in ("hedge", "fence", "wall"):
        return tags["barrier"], 0.6
    widths = {
        "motorway": 9,
        "trunk": 9,
        "primary": 8,
        "secondary": 7,
        "tertiary": 7,
        "residential": 5.6,
        "unclassified": 5,
        "living_street": 4.5,
        "service": 3.2,
        "track": 3,
        "cycleway": 2.2,
        "pedestrian": 4,
        "footway": 1.6,
        "path": 1.5,
        "steps": 1.6,
    }
    if not kind or kind.removesuffix("_link") not in widths:
        return None
    width = widths[kind.removesuffix("_link")]
    try:
        if "width" in tags:
            width = float(tags["width"].rstrip(" m"))
        elif "lanes" in tags:
            width = int(tags["lanes"]) * 3.2
    except ValueError:
        pass
    return kind, round(max(0.7, min(25, width)), 2)


def streets(path, tiles):
    import osmium
    from shapely import box, LineString, get_parts

    filt = osmium.filter.KeyFilter("highway", "barrier", "natural")
    for item in osmium.FileProcessor(path).with_locations().with_filter(filt):
        if item.is_node():
            kind = "tree" if item.tags.get("natural") == "tree" else item.tags.get("highway")
            if kind not in ("street_lamp", "tree"):
                continue
            x, y = project(item.location.lon, item.location.lat)
            key = int(x), int(y)
            if key in tiles:
                tiles[key]["points"].append([kind, round(x % 1, 6), round(y % 1, 6)])
        elif item.is_way() and (style := road(item.tags)):
            points = [project(p.lon, p.lat) for p in item.nodes if p.location.valid()]
            if len(points) < 2:
                continue
            xs, ys = zip(*points)
            for x in range(int(min(xs)), int(max(xs)) + 1):
                for y in range(int(min(ys)), int(max(ys)) + 1):
                    if (x, y) not in tiles:
                        continue
                    clipped = LineString(points).intersection(box(x, y, x + 1, y + 1))
                    for line in get_parts(clipped):
                        if line.geom_type == "LineString" and line.length > 0.00005:
                            uv = [[round(a - x, 6), round(b - y, 6)] for a, b in line.coords]
                            walk = item.tags.get("sidewalk", "")
                            tiles[x, y]["ways"].append([*style, uv, walk])


def prepare(keys, out, osm=None, lod=None, canopy=None):
    """Use one small batch per regional extract. Partition by z14, never by address."""
    survey = runpy.run_path(str(ROOT / "rsve-survey.py"))
    tiles = {key: dict(ways=[], points=[], solids=[], trees=[]) for key in keys}
    if osm:
        streets(osm, tiles)
    if lod:
        cells = {(x * 8 + i, y * 8 + j) for x, y in tiles for i in range(8) for j in range(8)}
        for path in sorted(lod.glob("*.gml")):
            for (i, j), house in survey["buildings"](path, cells):
                # Preserve actual CityGML faces and holes. Use fixed point UV and cm altitude.
                def ring(points):
                    return [
                        [round(((i % 8) * 2 + u) * 6250), round(((j % 8) * 2 + v) * 6250), round(h * 100)]
                        for u, v, h in points
                    ]

                def faces(key):
                    return [[ring(r) for r in polygon] for polygon in house[key]]

                tiles[i // 8, j // 8]["solids"].append(
                    [ring(house["outline"]), faces("roofs"), faces("walls")]
                )
    if canopy:
        import numpy as np
        import rasterio
        from rasterio.windows import from_bounds
        from rasterio.enums import Resampling

        unit = 40075016.68557849 / 16384
        with rasterio.open(canopy) as src:
            if src.crs.to_epsg() != 3857:
                raise ValueError("Expected Web Mercator canopy heights in metres")
            for (x, y), tile in tiles.items():
                bounds = ((x - 8192) * unit, (8191 - y) * unit, (x - 8191) * unit, (8192 - y) * unit)
                data = src.read(
                    1,
                    window=from_bounds(*bounds, src.transform),
                    out_shape=(2048, 2048),
                    boundless=True,
                    masked=True,
                    resampling=Resampling.bilinear,
                ).filled(0)
                data = np.pad(np.where((data > 0) & (data <= 80), data, 0).astype("f"), 8, "edge")
                for i in range(8):
                    for j in range(8):
                        patch = data[j * 256 : j * 256 + 272, i * 256 : i * 256 + 272]
                        tile["trees"].extend(
                            survey["crowns"](
                                patch, x * 8 + i, y * 8 + j, {(0, 0), (0, 1), (1, 0), (1, 1)}, 13
                            )
                        )
    out.mkdir(parents=True, exist_ok=True)
    for (x, y), tile in tiles.items():
        raw = json.dumps(tile, separators=(",", ":"), allow_nan=False).encode()
        (out / f"{x}-{y}.detailz").write_bytes(zlib.compress(raw, 4))
        print(x, y, {k: len(v) for k, v in tile.items()})
