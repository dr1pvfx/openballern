"""Build an offline collection of flyable GPX corridors from a local Protomaps extract."""

import argparse
import json
import math
import os
from pathlib import Path
import tempfile
from urllib.parse import quote

from . import build, export, geometry, planet, ride, routes
from .prepare import project


class LocalVectors:
    def __init__(self, path):
        self.path = path

    def get(self, z, x, y):
        return (self.path / f"{z}-{x}-{y}.pbf").read_bytes()


def course(path):
    from defusedxml import ElementTree as ET

    root = ET.parse(path)
    segments = root.findall(".//{*}trkseg")
    if len(segments) != 1:
        raise ValueError(f"{path.name} needs one continuous GPX segment")
    points, distance = [], 0.0
    for p in segments[0].findall("{*}trkpt"):
        lon, lat = float(p.get("lon")), float(p.get("lat"))
        h = float(p.findtext("{*}ele", "nan"))
        if not (-180 <= lon <= 180 and abs(lat) <= 85.051128 and -500 <= h <= 9000):
            raise ValueError(f"Invalid track position or elevation in {path.name}")
        if points:
            x, y = points[-1][:2]
            step = 111319.49 * math.hypot((lon - x) * math.cos(math.radians((lat + y) / 2)), lat - y)
            if step > 2000:
                raise ValueError(f"Discontinuous track in {path.name}")
            distance += step
        points.append((lon, lat, h, distance))
    if not 20 <= distance <= 500000 or len(points) > 250000:
        raise ValueError(f"Route outside game limits in {path.name}")
    views = {}
    routes.coverage((p[:2] for p in points), footprints=views)
    cells = set().union(*views.values())
    if not cells or len(cells) > 128:
        raise ValueError(f"Split {path.name} into smaller courses")
    return points, cells


def build_cell(source, x, y):
    tile = dict(x=x, y=y, version=1, style="game", credit=planet.CREDIT,
                objects=planet.objects(LocalVectors(source), x, y),
                heights=build.BASE["heights"](x, y, source))
    peaks = source / f"{x}-{y}.crowns"
    details = {}
    if peaks.is_file():
        trees = json.loads(peaks.read_bytes())
        if len(trees) > 5000 or any(not (0 <= u <= 1 and 0 <= v <= 1 and 0 < h <= 90 and 0 < w <= 12)
                                   for u, v, h, w in trees):
            raise ValueError(f"Invalid canopy data at {x},{y}")
        details = planet.place_trees(tile, trees)
    return geometry.compress(build.encode(dict(tile=tile, details=details)))


def summary(points):
    # Decimate by distance, keeping both ends. Full geometry stays in the GPX.
    samples = [points[0]]
    spacing = points[-1][3] / 640
    for point in points[1:-1]:
        if point[3] - samples[-1][3] >= spacing:
            samples.append(point)
    samples.append(points[-1])
    return [[round(x, 6), round(y, 6), round(h, 1), round(d, 1)] for x, y, h, d in samples]


def read_regions(pack, catalog):
    """Regional overlays are optional. Coordinates are always longitude, latitude."""
    path = pack / "regions.json"
    if not path.exists():
        return []
    regions = json.loads(path.read_bytes())
    if not isinstance(regions, list):
        raise ValueError("Expected a list of regions")
    names = {"World", "Europe"}

    def valid(x, y):
        return (type(x) in (float, int) and type(y) in (float, int)
                and -180 <= x <= 180 and -85.051128 <= y <= 85.051128)

    for region in regions:
        name, courses = region["name"], region["courses"]
        if not isinstance(name, str) or not name.strip() or name in names:
            raise ValueError("Expected a unique region name")
        names.add(name)
        if (not isinstance(courses, list) or not courses or len(set(courses)) != len(courses)
                or not set(courses).issubset(catalog)):
            raise ValueError(f"Unknown, missing or duplicate course in {name}")
        if not region["land"] or any(len(ring) < 3 or not all(valid(*p) for p in ring)
                                     for ring in region["land"]):
            raise ValueError(f"Invalid outline in {name}")
        for x, y, label, side in region.get("places", []):
            if not valid(x, y) or not isinstance(label, str) or side not in ("left", "right"):
                raise ValueError(f"Invalid place in {name}")
    return regions


def generate(pack, source, bundle, output):
    if output.exists():
        raise FileExistsError(output)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        stage = Path(tmp) / "pack"
        assemble(pack, source, bundle, stage)
        stage.rename(output)


def assemble(pack, source, bundle, output):
    catalog = json.loads((pack / "courses.json").read_bytes())
    credits = (pack / "Credits.txt").read_text(encoding="utf8").strip()
    if not catalog or not credits:
        raise ValueError("Provide course metadata and source credits")
    regions = read_regions(pack, catalog)
    entries, cells = [], set()
    output.mkdir(mode=0o700)
    for folder in ("Routes", "Fly", "Atlas"):
        (output / folder).mkdir()
    with tempfile.TemporaryDirectory(dir=output) as temp:
        cache = Path(temp)
        for name, (country, category, note) in catalog.items():
            if not name or Path(name).name != name or '\\' in name:
                raise ValueError("Expected course title without a directory")
            gpx = pack / "Routes" / (name + ".gpx")
            points, keys = course(gpx)
            for x, y in sorted(keys - cells):
                raw = build_cell(source, x, y)
                native = ride.pack(x, y, raw, planet.CANOPY)
                ride.write_cell(output / "Atlas", x, y, native)
                (cache / f"{x}-{y}").write_bytes(raw)
            cells.update(keys)
            (output / "Routes" / gpx.name).write_bytes(gpx.read_bytes())
            rows = ((x, y, (cache / f"{x}-{y}").read_bytes()) for x, y in sorted(keys))
            # Open above the interior of the course. Ride still starts at the first fix.
            middle = min(points, key=lambda p: abs(p[3] - points[-1][3] / 2))
            focus = project(*middle[:2])
            export.viewer(rows, output / "Fly" / (name + ".html"), bundle,
                          name, focus, gpx, credits, corridor=True)
            entries.append(dict(name=name, country=country, category=category, note=note,
                                path=quote(name, safe=""), tiles=len(keys), line=summary(points)))
            print(name, len(keys), "tiles", flush=True)
    (output / "tiles.json").write_text(json.dumps(sorted(cells)), encoding="utf8")
    (output / "Credits.txt").write_text(credits, encoding="utf8")
    template = Path(__file__).with_name("hotspots.html").read_text(encoding="utf8")
    land = json.loads((Path(__file__).parents[2] / "Resources/Land.json").read_bytes())
    data = json.dumps(dict(entries=entries, land=land, tiles=len(cells), regions=regions), allow_nan=False)
    (output / "Atlas.html").write_text(template.replace("__DATA__", data.replace("<", r"\u003c")), encoding="utf8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("pack", "source", "bundle", "out"):
        parser.add_argument("--" + key, type=Path, required=True)
    args = parser.parse_args()
    generate(args.pack, args.source, args.bundle, args.out)


if __name__ == "__main__":
    os.umask(0o077)
    main()
