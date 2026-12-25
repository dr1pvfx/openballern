#!/usr/bin/env python3
"""Refresh the optional Grand Prix surroundings from OSM and terrain tiles.

Run from the repo root with curl and Python 3.10+ with shapely>=2.0 and Pillow.
Fetch missing data and build with --fetch. With no flags, build from cache.
Validate packaged geometry with --check. Use the shared heavy queue for builds.

    scripts/heavy -- python3 scripts/grand-prix-maps.py --fetch
    scripts/heavy -- python3 scripts/grand-prix-maps.py --check

See Resources/GrandPrix/Surroundings-LICENSE.md for credits and limitations.
"""

import argparse
import collections
import itertools
import json
import math
import re
import statistics
import subprocess
import time
from pathlib import Path

from PIL import Image
from shapely import make_valid, set_precision
from shapely.geometry import LineString, Point, Polygon, box
from shapely.ops import polygonize, unary_union


RESOURCES = Path("Resources/GrandPrix")
CACHE = Path("dist/grand-prix-maps")
TERRAIN_ZOOM = 13
METRES_PER_DEGREE = math.pi * 6371008.8 / 180
REGIONS = {
    "-as": ("Azerbaijan", "Bahrain", "China", "India", "Japan", "Malaysia",
            "Qatar", "Saudi Arabia", "Singapore", "South Korea",
            "United Arab Emirates"),
    "-af": ("Morocco", "South Africa"),
    "-oc": ("Australia",),
    "-na": ("Canada", "Mexico", "United States of America"),
    "-sa": ("Argentina", "Brazil"),
}
# Request only the layers used by the scenery builder. Never query in-game.
SELECTORS = (
    "way[building]", "way[leisure=bleachers]", "way[highway=raceway]",
    'way[raceway]', 'way[service~"^pit_?lane$"]',
    'way[barrier~"^(guard_rail|retaining_wall|jersey_barrier|crash_barrier|tyre_wall)$"]',
    'way[surface~"^(gravel|sand)$"][area=yes]',
    'way[natural~"^(wood|water|coastline|sand|beach|scrub)$"]',
    'way[landuse~"^(forest|reservoir|basin|orchard)$"]',
    'way[waterway~"^(riverbank|dock)$"]',
)
AREAS = (
    'rel[type=multipolygon][natural~"^(wood|water|sand|beach|scrub)$"]',
    'rel[type=multipolygon][landuse~"^(forest|reservoir|basin|orchard)$"]',
)


def geographic(layout, x, z):
    lat, lon = layout["lat"], layout["lon"]
    return (lat - z / METRES_PER_DEGREE,
            lon + x / (METRES_PER_DEGREE * math.cos(math.radians(lat))))


def local(layout, loc):
    return ((loc["lon"] - layout["lon"]) * METRES_PER_DEGREE * math.cos(math.radians(layout["lat"])),
            (layout["lat"] - loc["lat"]) * METRES_PER_DEGREE)


def bounds(layouts, margin):
    points = [geographic(layout, *p) for layout in layouts for p in layout["points"]]
    lat, lon = zip(*points)
    dy = margin / METRES_PER_DEGREE
    dx = dy / math.cos(math.radians(layouts[0]["lat"]))
    return min(lat) - dy, min(lon) - dx, max(lat) + dy, max(lon) + dx


def contains(outer, inner):
    return (outer[0] <= inner[0] and outer[1] <= inner[1]
            and outer[2] >= inner[2] and outer[3] >= inner[3])


def download(url, *args):
    return subprocess.check_output([
        "curl", "--fail", "--silent", "--show-error", "--compressed",
        "--user-agent", "openballern map builder (+https://github.com/dr1pvfx/openballern)",
        "--max-time", "90", "--retry", "2", "--retry-delay", "8", *args, url,
    ])


def scenery(layouts, fetch):
    venue = layouts[0]["venue"]
    path = CACHE / (venue + ".json")
    if path.exists():
        data = json.loads(path.read_bytes())
        if contains(data["extent"], bounds(layouts, 260)):
            return data["elements"]
    if not fetch:
        raise RuntimeError(f"Missing area for {venue}, use --fetch")
    extent = bounds(layouts, 340)
    bbox = ",".join(f"{n:.6f}" for n in extent)
    # Preserve complete polygon rings across the bbox, omitting huge regional
    # relations such as the Caspian Sea. The coastline supplies the sea edge.
    # At Albert Park a service road doubles as the pit lane on race days.
    selectors = SELECTORS + (("way(28119448)",) if venue == "melbourne" else ())
    query = (f'[out:json][timeout:60][bbox:{bbox}];({";".join(selectors)};);out tags geom;'
             f'({";".join(AREAS)};)->.areas;rel.areas(if:count_members()<=200);out geom;')
    suffix = next((s for s, countries in REGIONS.items() if layouts[0]["country"] in countries), "")
    time.sleep(2)
    raw = download(f"https://ovp.dresel.systems/api{suffix}/interpreter",
                   "--get", "--data-urlencode", f"data={query}")
    data = json.loads(raw)
    if "remark" in data or not data.get("elements"):
        raise ValueError(f"{venue}: " + data.get("remark", "No elements in region"))
    data["extent"] = extent
    path.write_text(json.dumps(data, separators=(",", ":")))
    return data["elements"]


def load():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--layouts", type=Path, default=RESOURCES / "layouts.json")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--fetch", action="store_true", help="Download missing or expanded regions first")
    mode.add_argument("--check", action="store_true", help="Check packaged data against layouts")
    args = parser.parse_args()
    CACHE.mkdir(parents=True, exist_ok=True)
    by_venue = collections.defaultdict(list)
    for layout in json.loads(args.layouts.read_bytes()):
        if layout["mapped"]:
            by_venue[layout["venue"]].append(layout)
    return args, by_venue


def course(layout):
    points = layout["points"]
    return LineString(points + [points[0]])


def pixel(lat, lon):
    # Web Mercator XYZ, measured from the first pixel centre.
    scale = 256 << TERRAIN_ZOOM
    return ((lon + 180) * scale / 360 - .5,
            (1 - math.asinh(math.tan(math.radians(lat))) / math.pi) * scale / 2 - .5)


def elevation(layout, fetch):
    tiles = {}

    def sample(x, y):
        tile = x // 256, y // 256
        if tile not in tiles:
            suffix = f"{TERRAIN_ZOOM}/{tile[0]}/{tile[1]}.png"
            path = CACHE / suffix
            if not path.is_file() and fetch:
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(download("https://s3.amazonaws.com/elevation-tiles-prod/terrarium/" + suffix))
            with Image.open(path) as im:
                tiles[tile] = im.convert("RGB")
        r, g, b = tiles[tile].getpixel((x % 256, y % 256))
        return 256 * r + g + b / 256 - 32768

    line = course(layout)
    n = round(layout["length"] / 20)
    levels = []
    for i in range(n):
        pos = line.interpolate(i / n, normalized=True)
        px, py = pixel(*geographic(layout, pos.x, pos.y))
        x, y = math.floor(px), math.floor(py)
        dx, dy = px - x, py - y
        levels.append(sum(sample(x + u, y + v) * wx * wy
                          for u, wx in enumerate((1 - dx, dx))
                          for v, wy in enumerate((1 - dy, dy))))

    return smooth_profile(layout, levels)


# Approximate ranges from Formula 1's 2016 elevation survey. On street
# circuits these keep rooftops from contributing tens of metres of climb.
RELIEF = {
    "spa-francorchamps": 102.2, "spielberg": 63.5, "interlagos": 43, "monaco": 42,
    "suzuka": 40.4, "hungaroring": 34.7, "austin": 30.9, "catalunya": 29.6,
    "baku": 26.8, "sepang": 22, "bahrain": 16.9, "monza": 12.8, "silverstone": 11.3,
    "yas-marina": 10.7, "shanghai": 7.4, "marina-bay": 5.3, "montreal": 5.2,
    "hockenheimring": 4.3, "mexico-city": 2.8, "melbourne": 2.6, "sochi": 1.9,
    # Jeddah's official track hire brochure describes a level course.
    "jeddah": 0,
}


def smooth_profile(layout, levels):
    n = len(levels)
    venue = layout["venue"]
    if venue == "monaco":
        # The raster sees the hotel roof above the tunnel. Rejoin the
        # low waterfront at Portier and stay there through the harbour.
        line = course(layout)
        anchors = ((43.73703, 7.42219), (43.74076, 7.43035), (43.73458, 7.42135))
        turn, portier, straight = [
            line.project(Point(local(layout, dict(lat=lat, lon=lon))), normalized=True)
            for lat, lon in anchors
        ]
        if turn < portier < straight:
            for i, level in enumerate(levels):
                if i / n <= turn or i / n >= portier:
                    levels[i] = min(level, 6 if i / n < turn or i / n > straight else 4)
    elif venue == "baku":
        # The castle section rises well above a mostly level seafront.
        levels = [max(-22, v - 10) for v in levels]

    # Smooth cyclically across start/finish and limit DEM outliers from
    # trees, bridges and buildings. The median rejects individual spikes.
    levels = [statistics.median(levels[j % n] for j in range(i - 3, i + 4)) for i in range(n)]
    weights = [math.exp(-.5 * (j / 2.8) ** 2) for j in range(-9, 10)]
    levels = [sum(w * levels[(i + j - 9) % n] for j, w in enumerate(weights)) / sum(weights)
              for i in range(n)]
    lo, hi = min(levels), max(levels)
    relief = RELIEF.get(venue, hi - lo)
    if venue == "buenos-aires":
        # Radar artefacts on the lake produce a sawtooth below sea level.
        relief = min(5, hi - lo)
    # Longer historic configurations can cover very different terrain.
    if layout["length"] < 8500 and hi > lo:
        base = lo if venue == "monaco" else (lo + hi - relief) / 2
        levels = [base + (v - lo) * relief / (hi - lo) for v in levels]
    # Two passes in each direction propagate the grade limit over the seam.
    delta = layout["length"] / n * .135
    for _ in range(2):
        for i in range(n * 2):
            levels[i % n] = min(levels[i % n], levels[(i - 1) % n] + delta)
        levels.reverse()
    result = [round((levels[i - 1] + 2 * h + levels[(i + 1) % n]) / 4, 2)
              for i, h in enumerate(levels)]
    return result + [result[0]]


def parts(shape, kind):
    if shape.is_empty:
        return
    if isinstance(shape, kind):
        yield shape
    elif hasattr(shape, "geoms"):
        for member in shape.geoms:
            yield from parts(member, kind)


def pieces(shape, kind):
    """Split long scenery into small local meshes with no interior rings."""
    for part in parts(shape, kind):
        if part.length < 2 or (kind is Polygon and part.area < 4):
            continue
        x0, y0, x1, y1 = part.bounds
        if kind is Polygon and part.interiors:
            # Bisect a hole so it becomes an exterior notch in both halves.
            hole = Polygon(part.interiors[0])
            axis = 0 if hole.bounds[2] - hole.bounds[0] > hole.bounds[3] - hole.bounds[1] else 1
            cut = hole.representative_point().coords[0][axis]
        elif max(x1 - x0, y1 - y0) > 200:
            axis = 0 if x1 - x0 > y1 - y0 else 1
            cut = ((x0 + x1) if axis == 0 else (y0 + y1)) / 2
        else:
            yield part
            continue
        left = [x0 - 1, y0 - 1, x1 + 1, y1 + 1]
        right = left.copy()
        left[axis + 2] = cut
        right[axis] = cut
        for clip in (left, right):
            yield from pieces(part.intersection(box(*clip)), kind)


def feature(kind, height, shape, tolerance):
    cls = LineString if kind == "barrier" else Polygon
    for part in pieces(shape.simplify(tolerance), cls):
        # Snap after the cuts so even very narrow holes can be bisected.
        for piece in parts(set_precision(part, .1), cls):
            if cls is Polygon and (piece.interiors or piece.area < 4):
                continue
            coords = piece.coords[:] if cls is LineString else piece.exterior.coords[:-1]
            points = [[round(x, 1), round(y, 1)] for x, y in coords]
            yield dict(kind=kind, height=round(height, 1), points=points)


def lines(layout, way):
    for available, group in itertools.groupby(way.get("geometry", []), bool):
        if available:
            coords = [local(layout, point) for point in group]
            if len(coords) >= 2:
                yield LineString(coords)


def area(layout, element):
    if element["type"] == "relation":
        outer, inner = [], []
        for member in element["members"]:
            rings = inner if member["role"] == "inner" else outer
            rings.extend(lines(layout, member))
        return unary_union(list(polygonize(outer))).difference(unary_union(list(polygonize(inner))))
    for line in lines(layout, element):
        if line.is_closed and len(line.coords) >= 4:
            return make_valid(Polygon(line))
    return Polygon()


def ocean(coast, frame):
    # OSM coastlines run with water on the right, which becomes left in
    # Cartesian coordinates after projecting north to negative z.
    shore = [s for c in coast for s in parts(c.intersection(frame), LineString) if s.length > .5]
    if not shore:
        return []
    seaward = []
    for line in shore:
        m = line.length / 2
        a, b = line.interpolate(m - .1), line.interpolate(m + .1)
        p = line.interpolate(m)
        seaward.append(Point(p.x - (b.y - a.y), p.y + (b.x - a.x)))
    return [patch for patch in polygonize(unary_union([frame.boundary, *shore]))
            if any(patch.covers(p) for p in seaward)]


def metres(value):
    match = re.match(r"^(\d+(?:[.,]\d+)?)\s*(ft|feet|')?", value.strip())
    if not match:
        return 0
    return float(match[1].replace(",", ".")) * (.3048 if match[2] else 1)


def name(tags):
    return " ".join(tags.get(key, "") for key in ("name", "name:en", "ref")).lower()


def is_pit(tags):
    return (tags.get("service") in ("pit_lane", "pitlane")
            or tags.get("raceway") in ("pit_lane", "pitlane", "pit_entry", "pit_exit")
            or (tags.get("highway") == "raceway"
                and not re.search(r"kart|pit straight", name(tags))
                and re.search(r"\b(pit\b|pitlane|pitstraat|boxengasse|boxenstraße|bokszutca|stands?\b)|^boxes\b",
                              name(tags))))


# Several facilities have no race-day tag. Use the mapped ways beside
# the pit straight to identify their lanes and garages.
PIT_LANES = {
    28119448,                 # Albert Park
    188019426,                # Buddh
    107371138, 107371147,     # Shanghai
    306234479,                # Sochi
}
PIT_BUILDINGS = {
    321789092, 321789093, 321789094, 321789095, 321789097, 993669986,  # Albert Park
    187123416,                # Bahrain
    188019421,                # Buddh
    156328694,                # Shanghai
    250086800,                # Sochi
}


def building(way, polygon, lane):
    tags = way["tags"]
    style = tags.get("building")
    if way["id"] in PIT_BUILDINGS:
        kind, fallback = "pit", 12
    elif (way["id"] == 169886092  # Main grandstand at Buddh
          or style == "grandstand" or tags.get("leisure") == "bleachers"
          or re.search(r"\b(grand ?stand|trib[uü]n|bleacher|arquibancada)", name(tags))):
        kind, fallback = "stand", 10
    elif (re.search(r"\b(pit\b|pitlane|box(?:es|engebäude)?\b)", name(tags))
          or (not lane.is_empty and polygon.area > 800 and polygon.length > 200
              and polygon.length ** 2 / polygon.area > 29 and polygon.distance(lane) < 14)):
        kind, fallback = "pit", 12
    else:
        kind = "building"
        if style in {"garage", "garages", "shed", "carport", "kiosk", "hut"}:
            fallback = 3
        elif style in {"hotel", "apartments", "office", "hospital"}:
            fallback = 19
        elif style in {"church", "cathedral", "stadium", "mosque"}:
            fallback = 22
        else:
            fallback = 5 if polygon.area < 120 else 8
    height = metres(tags.get("height", "")) or 3.2 * metres(tags.get("building:levels", ""))
    return kind, height if 1 <= height < 600 else fallback


def ground(tags):
    nature = tags.get("natural")
    use = tags.get("landuse")
    if nature in ("wood", "scrub") or use in ("forest", "orchard"):
        return "wood"
    if (nature == "water" or use in ("reservoir", "basin")
            or tags.get("waterway") in ("riverbank", "dock")):
        return "water"
    if (nature in ("sand", "beach") or tags.get("surface") in ("sand", "gravel")
            or tags.get("raceway") == "gravel trap"):
        return "sand"
    return None


def features(layout, elements):
    route = course(layout)
    # Keep the whole racing surface clear even when the layout represents
    # a historic configuration or a modern building crosses the route.
    clearance = route.buffer(9, quad_segs=3)
    near = route.simplify(4).buffer(240, quad_segs=4)
    rail_zone = route.simplify(.5).buffer(60, quad_segs=3).difference(clearance)
    lane = unary_union([line for e in elements
                        if e["id"] in PIT_LANES or is_pit(e["tags"])
                        for line in lines(layout, e)])
    lane_area = lane.buffer(4, quad_segs=2).intersection(near)
    yield from feature("pit_lane", 0, lane_area, .4)
    lots = collections.defaultdict(list)
    coast = []
    for element in elements:
        tags = element["tags"]
        if tags.get("natural") == "coastline":
            coast.extend(lines(layout, element))
        elif tags.get("building") or tags.get("leisure") == "bleachers":
            if tags.get("building") in {"no", "construction", "collapsed", "ruins", "demolished"}:
                continue
            for polygon in parts(area(layout, element), Polygon):
                if polygon.area < 14 or not polygon.intersects(near):
                    continue
                kind, height = building(element, polygon, lane)
                if kind == "building" and height < 16 and polygon.distance(route) > 165:
                    continue
                footprint = polygon.difference(clearance) if polygon.intersects(clearance) else polygon
                if footprint.area >= .45 * polygon.area:
                    yield from feature(kind, height, footprint, .42)
        elif tags.get("barrier") in ("guard_rail", "retaining_wall", "jersey_barrier",
                                     "crash_barrier", "tyre_wall"):
            height = metres(tags.get("height", "")) or .9
            for line in lines(layout, element):
                yield from feature("barrier", height, line.intersection(rail_zone), .55)
        elif kind := ground(tags):
            poly = area(layout, element)
            if poly.intersects(near):
                lots[kind].append(poly.intersection(near))
    lots["water"].extend(ocean(coast, near.envelope))
    for kind, shapes in sorted(lots.items()):
        ground_cover = unary_union(shapes).intersection(near).difference(clearance)
        yield from feature(kind, 0, ground_cover, .6 if kind == "sand" else 1.4)


def validate(layout, data):
    levels = data["elevation"]
    if (len(levels) != round(layout["length"] / 20) + 1 or levels[0] != levels[-1]
            or not all(math.isfinite(v) for v in levels)
            or max(abs(a - b) for a, b in itertools.pairwise(levels)) > 2.8):
        raise ValueError(f"{layout['id']} invalid elevation profile")
    if not data["features"]:
        raise ValueError(f"{layout['id']} missing scenery")
    for item in data["features"]:
        shape = (LineString if item["kind"] == "barrier" else Polygon)(item["points"])
        if (not shape.is_valid or shape.is_empty or not (0 <= item["height"] < 600)
                or item["kind"] not in {"building", "stand", "pit", "pit_lane", "sand",
                                        "wood", "water", "barrier"}):
            raise ValueError(f"{layout['id']} invalid scenery {item}")


def main():
    args, groups = load()
    output = RESOURCES / "surroundings.json"
    data = json.loads(output.read_bytes()) if args.check else {}
    ids = {layout["id"] for layouts in groups.values() for layout in layouts}
    if not ids or (args.check and data.keys() != ids):
        raise ValueError("Check mapped layout IDs against the packaged scenery")
    counts = collections.Counter()
    for venue, layouts in groups.items():
        if not args.check:
            elements = scenery(layouts, args.fetch)
        for layout in layouts:
            key = layout["id"]
            if not args.check:
                data[key] = {"elevation": elevation(layout, args.fetch),
                             "features": list(features(layout, elements))}
            validate(layout, data[key])
            counts.update(item["kind"] for item in data[key]["features"])
        print(venue, len(layouts), flush=True)
    if not args.check:
        rows = [json.dumps(key) + ":" + json.dumps(data[key], separators=(",", ":"), allow_nan=False)
                for key in sorted(ids)]
        output.write_text("{\n" + ",\n".join(rows) + "\n}\n")
    print(f"{len(ids)} courses in {len(groups)} venues, {output.stat().st_size:,} bytes")
    print(dict(counts))


if __name__ == "__main__":
    main()
