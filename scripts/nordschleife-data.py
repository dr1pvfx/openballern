#!/usr/bin/env python3
"""Build the full modern Nordschleife course and its local terrain.

Run from the root of a managed checkout. See Nordschleife-LICENSE.md for
sources, dependencies, verification, processing notes and limitations.
"""
import argparse
import collections
import hashlib
import importlib.util
import json
import math
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path

CACHE = Path("dist/nordschleife")
OUT = Path("Resources/GrandPrix/Nordschleife.json")
LENGTH = 20832
T13_MARKER, T13_WAY = 344795876, 41395670
# Local tangent lengths of a degree of longitude and latitude at T13 on WGS84.
EAST, NORTH = 71192.1, 111235.58


def local(origin, node):
    return ((node["lon"] - origin["lon"]) * EAST, (origin["lat"] - node["lat"]) * NORTH)


def lap(elements):
    """Follow the connected one-way raceway through every named section."""
    from shapely.geometry import LineString, Point
    marker = next(e for e in elements if e["id"] == T13_MARKER and e["type"] == "node")
    outgoing = collections.defaultdict(list)
    for way in elements:
        if way["type"] == "way" and way["tags"].get("highway") == "raceway":
            outgoing[way["nodes"][0]].append(way)
    way = next(e for e in elements if e["id"] == T13_WAY and e["type"] == "way")
    track, visited = [], set()
    while way["id"] not in visited:
        visited.add(way["id"])
        track.append(way)
        way, = outgoing[way["nodes"][-1]]
    if way["id"] != T13_WAY or any(w["tags"]["oneway"] != "yes" for w in track):
        raise ValueError("Check connectivity and direction at T13")
    start = LineString([local(marker, n) for n in way["geometry"]])
    anchor = start.interpolate(start.project(Point(0, 0)))
    layout = dict(id="gpnordschleife", venue="nurburgring", name="Nürburgring · Nordschleife",
                  country="Germany", seasons="", length=LENGTH, mapped=True,
                  lat=round(marker["lat"] - anchor.y / NORTH, 8),
                  lon=round(marker["lon"] + anchor.x / EAST, 8))
    # Insert the timing line, split the first way, then rotate the closed loop.
    cut = next(i for i, p in enumerate(start.coords)
               if start.project(Point(p)) > start.project(anchor))
    points, sections = [], []
    for way in track:
        sections.append((len(points), way["tags"]))
        points.extend([[round(x, 2), round(z, 2)]
                       for x, z in (local(layout, n) for n in way["geometry"][:-1])])
    layout["points"] = [[0, 0]] + points[cut:] + points[:cut]
    path, knots = interpolate(layout["points"])
    layout["points"], path, knots = fair_line(path, knots)
    spans = [(0, "T13", float(track[0]["tags"]["width"]))]
    for i, tags in sections[1:] + sections[:1]:
        name = tags.get("name", spans[-1][1])
        if name == "Nürburgring Nordschleife":
            name = "Döttinger Höhe"
        width = float(tags["width"])
        if (name, width) != spans[-1][1:]:
            spans.append((round(knots[(i-cut) % len(points)+1]), name, width))
    return layout, [dict(start=s, name=k, width=w) for s, k, w in spans], path


def interpolate(points):
    """Use GrandPrix.Line.resample's cubic tangents and arc-length stations."""
    import numpy as np
    knots, samples = [], []
    for i, b in enumerate(points):
        a, c, d = points[i-1], points[(i+1) % len(points)], points[(i+2) % len(points)]
        ab, bc, cd = math.dist(a, b), math.dist(b, c), math.dist(c, d)
        v0 = min(bc, 1.8*ab) / (ab+bc)
        v1 = min(bc, 1.8*cd) / (bc+cd)
        knots.append(len(samples))
        steps = max(3, math.ceil(bc/2))
        for j in range(steps):
            t = j/steps
            samples.append([b[k] + (c[k]-b[k])*t*t*(3-2*t)
                            + ((c[k]-a[k])*v0*(1-t) - (d[k]-b[k])*v1*t)*t*(1-t)
                            for k in (0, 1)])
    xy = np.asarray(samples + [points[0]])
    arc = np.r_[0, np.cumsum(np.linalg.norm(np.diff(xy, axis=0), axis=1))]
    if abs(arc[-1] - LENGTH) > 60:
        raise ValueError(f"Check surveyed length, spline measures {arc[-1]:.1f} m")
    arc *= LENGTH / arc[-1]
    result = np.column_stack([np.interp(np.arange(LENGTH), arc, coord) for coord in xy.T])
    return result, arc[knots]


def fair_line(path, knots):
    """Soften tightly digitised bends without rounding the timing line away."""
    import numpy as np
    # Raw knots less than half a metre apart introduced brief 8° changes of
    # heading. A 4 m Gaussian fit keeps the lateral displacement under 60 cm.
    weights = np.exp(-.5 * (np.arange(-12, 13) / 4)**2)
    smooth = np.column_stack([np.convolve(np.pad(col, 12, mode="wrap"),
                                          weights/weights.sum(), mode="valid") for col in path.T])
    smooth[0] = [0, 0]
    # Sample every 3 m on tight turns, every 12 m elsewhere.
    bend = np.linalg.norm(np.roll(smooth, 1, axis=0) + np.roll(smooth, -1, axis=0) - 2*smooth, axis=1)
    dense = bend.reshape(-1, 12).max(axis=1) > .01
    keep = np.repeat(dense | np.roll(dense, 1) | np.roll(dense, -1), 4)
    keep[::4] = True
    points = smooth[::3][keep].round(3).tolist()
    result, arc = interpolate(points)
    projected = np.interp(knots, np.r_[np.arange(0, LENGTH, 3)[keep], LENGTH], np.r_[arc, LENGTH])
    curvature = np.linalg.norm(np.roll(result, 1, axis=0) + np.roll(result, -1, axis=0) - 2*result, axis=1)
    if curvature.max() > 1/15 or np.max(np.abs(projected-knots)) > 2:
        raise ValueError("Check bend radii and section registration")
    return points, result, projected


def features(layout, elements, path):
    from shapely import segmentize
    from shapely.geometry import LineString, Polygon
    from shapely.ops import unary_union
    # Reuse the GP scenery importer's polygon repair, clipping, subdivision and
    # building classification, with our local WGS84 projection for consistency.
    spec = importlib.util.spec_from_file_location("gp_maps", Path(__file__).with_name("grand-prix-maps.py"))
    maps = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(maps)
    maps.local = local
    route = LineString([*path[::4], path[0]])
    near = route.buffer(160, quad_segs=4)
    rail_zone = route.buffer(50, quad_segs=3)
    clearance = route.buffer(7, quad_segs=3)
    ground = collections.defaultdict(list)
    barriers = {"guard_rail": ("barrier", 0.9), "jersey_barrier": ("barrier", 1.1),
                "fence": ("fence", 2.7)}
    for entry in elements:
        tags = entry.get("tags", {})
        if tags.get("barrier") in barriers:
            kind, default = barriers[tags["barrier"]]
            height = maps.metres(tags.get("height", "")) or default
            for line in maps.lines(layout, entry):
                for part in maps.pieces(line.intersection(rail_zone), LineString):
                    # Some ways are kilometres long and sparsely surveyed on
                    # straights. Keep short spans for following crests and dips.
                    points = [[round(x, 2), round(z, 2)] for x, z in segmentize(part, 5).coords]
                    yield dict(kind=kind, height=height, points=points)
        elif tags.get("building") or tags.get("leisure") == "bleachers":
            if tags.get("building") in {"no", "construction", "collapsed", "ruins", "demolished"}:
                continue
            for polygon in maps.parts(maps.area(layout, entry), Polygon):
                if polygon.area < 8 or not polygon.intersects(near) or polygon.intersects(clearance):
                    continue
                kind, height = maps.building(entry, polygon, LineString())
                yield from maps.feature(kind, height, polygon, .18)
        elif kind := maps.ground(tags):
            poly = maps.area(layout, entry)
            if poly.intersects(near):
                ground[kind].append(poly.intersection(near))
    for kind, shapes in sorted(ground.items()):
        cover = unary_union(shapes).difference(clearance)
        yield from maps.feature(kind, 0, cover, .35 if kind == "sand" else .85)


def download(url, output, *extra):
    if not output.exists():
        tmp = output.with_suffix(".part")
        subprocess.run(["curl", "--fail", "--silent", "--show-error", "--compressed",
                        "--max-time", "120", "--retry", "3", "--retry-delay", "4",
                        "--user-agent", "openballern map builder (+https://github.com/dr1pvfx/openballern)",
                        *extra, "-o", str(tmp), url], check=True)
        tmp.replace(output)


def sources(fetch):
    source = CACHE / "map.json"
    if fetch:
        CACHE.mkdir(parents=True, exist_ok=True)
        selectors = (
            "way[building]", "way[leisure=bleachers]", "way[highway=raceway]", "way[raceway]",
            "way[barrier]", 'way[surface~"^(gravel|sand)$"][area=yes]',
            'way[natural~"^(wood|water|coastline|sand|beach|scrub)$"]',
            'way[landuse~"^(forest|reservoir|basin|orchard)$"]', 'way[waterway~"^(riverbank|dock)$"]',
            f"node({T13_MARKER})",
        )
        query = ('[out:json][timeout:60][bbox:50.334,6.916,50.385,7.011];('
                 + ";".join(selectors) + ';);out geom;'
                 '(rel[type=multipolygon][natural~"^(wood|water|sand|beach|scrub)$"];'
                 'rel[type=multipolygon][landuse~"^(forest|reservoir|basin|orchard)$"];'
                 ')->.areas;rel.areas(if:count_members()<=200);out geom;')
        download("https://ovp.dresel.systems/api/interpreter", source,
                 "--get", "--data-urlencode", f"data={query}")
    data = json.loads(source.read_bytes())
    if data.get("remark"):
        raise ValueError(data["remark"])
    return data["elements"]


def terrain_source(layout, fetch):
    import numpy as np
    import rasterio
    from pyproj import Transformer
    from shapely.geometry import LineString, box

    listing = CACHE / "list.meta4"
    source = "https://geobasis-rlp.de/data/dgm1/current"
    if fetch:
        download(source + "/meta4/dgm1_tif_07131.meta4", listing)
    tiles = {item.attrib["name"].rsplit("_", 1)[0]: item
             for item in ET.parse(listing).getroot().findall("{*}file")}
    transform = Transformer.from_crs(4326, 25832, always_xy=True)

    def project(xz):
        return transform.transform(layout["lon"] + xz[:, 0] / EAST,
                                   layout["lat"] - xz[:, 1] / NORTH)

    route = LineString(np.column_stack(project(np.array(layout["points"] + [[0, 0]]))))
    x0, y0, x1, y1 = [int(a // 1000) for a in route.buffer(180).bounds]
    grid = np.full(((y1-y0+1)*1000, (x1-x0+1)*1000), np.nan, dtype=np.float32)
    for x in range(x0, x1+1):
        for y in range(y0, y1+1):
            if route.distance(box(x*1000, y*1000, x*1000+1000, y*1000+1000)) > 180:
                continue
            tile = tiles[f"dgm1_32_{x}_{y}_1_rp"]
            name = tile.attrib["name"]
            path = CACHE / name
            if fetch:
                download(f"{source}/tif/{name}", path)
            if hashlib.sha256(path.read_bytes()).hexdigest() != tile.find("{*}hash").text:
                raise ValueError(f"{name} does not match the state survey index")
            with rasterio.open(path) as src:
                if src.shape != (1000, 1000) or (src.bounds.left, src.bounds.bottom) != (1000*x, 1000*y):
                    raise ValueError(f"Unexpected DGM1 raster {path}")
                j, i = (y-y0)*1000, (x-x0)*1000
                grid[j:j+1000, i:i+1000] = src.read(1)[::-1]

    def sample(xz):
        east, north = project(xz)
        u, v = east - 1000*x0 - .5, north - 1000*y0 - .5
        i, j = np.floor(u).astype(int), np.floor(v).astype(int)
        fx, fy = u-i, v-j
        h = sum(grid[j+b, i+a]*wx*wy for a, wx in enumerate((1-fx, fx))
                for b, wy in enumerate((1-fy, fy)))
        if not np.all((h > 200) & (h < 800)):
            raise ValueError("Check DGM1 coverage")
        return h

    return sample


def terrain_grid(path, sample):
    """Sparse 10 m terrain grid in rider-local coordinates with decimetre heights."""
    import numpy as np
    from shapely import contains_xy
    from shapely.geometry import LineString
    mask = LineString([*path[::4], path[0]]).buffer(171)
    x0, z0, x1, z1 = mask.bounds
    x, z = np.meshgrid(np.arange(math.ceil(x0/10), math.floor(x1/10)+1),
                       np.arange(math.ceil(z0/10), math.floor(z1/10)+1))
    inside = contains_xy(mask, 10*x, 10*z)
    indices = np.column_stack((x[inside], z[inside]))
    heights = np.rint(sample(10*indices) * 10).astype(int)
    return np.column_stack((indices, heights)).tolist()


# At the five road bridges the bare-earth model samples the road underneath.
# Edge stations include a short margin beyond the deck void on both sides.
DECKS = ((155, 201), (1897, 1949), (8016, 8061), (17909, 17955), (20758, 20801))


def road_profile(path, sample):
    import numpy as np
    # Positive is uphill towards the right edge, as in GrandPrix.Banking.
    forward = np.roll(path, -1, axis=0) - np.roll(path, 1, axis=0)
    right = np.column_stack((-forward[:, 1], forward[:, 0])) / np.linalg.norm(forward, axis=1)[:, None]
    heights = sample(path)
    slope = (sample(path + 2*right) - sample(path - 2*right)) / 4
    for start, end in DECKS:
        # Match the approach and exit grades on cambered, curved decks.
        t = np.linspace(0, 1, end-start+1)
        a = (heights[start] - heights[start-10]) * (end-start)/10
        b = (heights[end+10] - heights[end]) * (end-start)/10
        heights[start:end+1] = (heights[start] + (heights[end]-heights[start])*t*t*(3-2*t)
                                + (a*(1-t) - b*t)*t*(1-t))
        slope[start:end+1] = (1-t)*slope[start] + t*slope[end]

    def smooth(data, sigma, precision):
        # Mild circular filtering removes lidar noise without flattening crests.
        radius = 3*sigma
        weights = np.exp(-.5 * (np.arange(-radius, radius+1) / sigma)**2)
        out = np.convolve(np.pad(data, radius, mode="wrap"), weights/weights.sum(), mode="valid")
        values = out.round(precision).tolist()
        return values + [values[0]]

    return smooth(heights, 4, 4), smooth(slope, 5, 5)


def validate(data):
    layout, scenery = data["layout"], data["surroundings"]
    points, levels, slopes = layout["points"], scenery["elevation"], data["crossfall"]
    if (layout["id"] != "gpnordschleife" or layout["length"] != LENGTH or points[0] != [0, 0]
            or abs(layout["lat"] - 50.33781226) > .00005 or abs(layout["lon"] - 6.95075141) > .00005):
        raise ValueError("Check T13 start line")
    segments = [math.dist(a, b) for a, b in zip(points, points[1:] + points[:1])]
    if not (len(points) >= 1000 and min(segments) > .1 and abs(sum(segments)-LENGTH) < 70):
        raise ValueError("Check closed centreline geometry")
    spans = data["sections"]
    if (spans[0]["name"] != "T13" or spans[0]["start"] != 0
            or not all(0 <= a["start"] < b["start"] < LENGTH for a, b in zip(spans, spans[1:]))
            or not all(s["name"] and 6 <= s["width"] <= 13 for s in spans)):
        raise ValueError("Invalid section widths or distances")
    for section, distance in (("Sabine-Schmitz-Kurve", 188), ("Breidscheid", 7661),
                              ("Karussell", 12041), ("Mini-Karussell", 16845),
                              ("Döttinger Höhe", 17918), ("Hohenrain", 20382)):
        if not any(s["name"] == section and abs(s["start"]-distance) < 10 for s in spans):
            raise ValueError(f"Check lap direction and section registration at {section}")
    if any(len(arr) != LENGTH+1 or arr[0] != arr[-1] for arr in [levels, slopes]):
        raise ValueError("Discontinuous elevation or camber")
    grades = [b-a for a, b in zip(levels, levels[1:])]
    ascent = sum(max(0, rise) for rise in grades)
    if not (500 < ascent < 535 and 330 < min(levels) < 340 and 620 < max(levels) < 630
            and min(levels) == min(levels[8050:8200]) and max(levels) == max(levels[100:300])
            and all(abs(g) < .17 for g in grades) and all(abs(s) < .2 for s in slopes)
            and max(slopes[12060:12170]) > .12 and max(slopes[17030:17065]) > .12):
        raise ValueError("Check grades and crossfall at the bowls and bridges")
    for a, b in DECKS:
        if max(map(abs, grades[a:b])) > .07:
            raise ValueError(f"Check bridge deck at {a}")
    terrain = data["terrain"]
    if (len(terrain) < 62000 or len({(x,z) for x,z,_ in terrain}) != len(terrain)
            or not all(2000 < h < 8000 for _,_,h in terrain)):
        raise ValueError("Missing or repeated terrain nodes")
    features = scenery["features"]
    counts = collections.Counter()
    lengths = collections.Counter()
    for item in features:
        kind, shape = item["kind"], item["points"]
        linear = kind in {"barrier", "fence"}
        if (len(shape) < (2 if linear else 3) or not 0 <= item["height"] < 100
                or not all(math.isfinite(x) and math.isfinite(z) for x,z in shape)):
            raise ValueError(f"Invalid {kind} geometry")
        counts[kind] += 1
        if linear:
            lengths[kind] += sum(math.dist(a, b) for a,b in zip(shape, shape[1:]))
    if (lengths["barrier"] < 39000 or lengths["fence"] < 9000
            or counts["wood"] < 100 or counts["building"] < 10):
        raise ValueError(f"Check trackside coverage {lengths} {counts}")
    print(f"{len(points)} centreline knots, {len(spans)} sections, {len(terrain)} terrain nodes")
    print(f"{ascent:.1f} m ascent, {min(levels):.1f}…{max(levels):.1f} m, "
          f"{lengths['barrier']:.0f} m barriers, {lengths['fence']:.0f} m fencing")
    print(dict(counts))


def encode(data):
    def compact(value):
        return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False)

    def array(values, size):
        lines = [",".join(map(compact, values[i:i+size])) for i in range(0, len(values), size)]
        return "[\n" + ",\n".join(lines) + "\n]"

    layout, scenery = dict(data["layout"]), data["surroundings"]
    points = layout.pop("points")
    return ('{\n"layout":' + compact(layout)[:-1] + ',"points":' + array(points, 10)
            + '},\n"sections":' + array(data["sections"], 1)
            + ',\n"surroundings":{"features":' + array(scenery["features"], 1)
            + ',"elevation":' + array(scenery["elevation"], 24)
            + '},\n"crossfall":' + array(data["crossfall"], 24)
            + ',\n"terrain":' + array(data["terrain"], 12) + '\n}\n')


def package(data):
    validate(data)
    OUT.write_text(encode(data), encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="Validate the shipped file without GIS libraries")
    mode.add_argument("--fetch", action="store_true", help="Download missing survey data into dist/")
    mode.add_argument("--verify", action="store_true", help="Compare a rebuild from cache with the shipped data")
    args = parser.parse_args()
    if args.check:
        validate(json.loads(OUT.read_bytes()))
        return
    elements = sources(args.fetch)
    layout, sections, path = lap(elements)
    sample = terrain_source(layout, args.fetch)
    heights, slopes = road_profile(path, sample)
    scenery = dict(features=list(features(layout, elements, path)), elevation=heights)
    data = dict(layout=layout, sections=sections, surroundings=scenery,
                terrain=terrain_grid(path, sample), crossfall=slopes)
    if args.verify:
        validate(data)
        if encode(data) != OUT.read_text(encoding="utf-8"):
            raise ValueError("Survey, projection or geometry differs from packaged Nordschleife")
    else:
        package(data)


if __name__ == "__main__":
    main()
