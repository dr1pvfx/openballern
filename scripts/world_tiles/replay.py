"""Build one private offline replay from a timed GPX and installed Atlas cells.

With the viewer dependencies installed in $WEB and NODE_PATH=$WEB/node_modules:
  "$WEB/node_modules/.bin/esbuild" scripts/world_tiles/replay.js --bundle --minify --outfile="$WEB/replay.js"
  python3 -m scripts.world_tiles.replay ride.gpx Atlas "$WEB/replay.js" private.html

Run via scripts/heavy. Requires Shapely 2. Optionally add --survey for local
prepare.py detailz files and --credit for their attribution. Use --qwen with
the archived pre-PRO Atlas directory for an A/B comparison. Do not publish
the result. It contains exact track positions and times.
"""

import argparse
import base64
import datetime as dt
import json
import math
from pathlib import Path
import xml.etree.ElementTree as ET
import zlib

from . import geometry
from .build import encode, inflate
from .prepare import project


def track(path):
    segments = ET.parse(path).findall(".//{*}trkseg")
    if len(segments) != 1:
        raise ValueError("Choose one continuous GPX track segment")
    samples = []
    for node in segments[0].findall("{*}trkpt"):
        lon, lat = float(node.get("lon")), float(node.get("lat"))
        if not (-180 <= lon < 180 and -85 <= lat <= 85):
            raise ValueError("Invalid GPX location")
        time = dt.datetime.fromisoformat(node.findtext("{*}time", "").replace("Z", "+00:00"))
        if time.tzinfo is None or (samples and time <= samples[-1][2]):
            raise ValueError("GPX timestamps must include an offset and increase")
        elevation = node.findtext("{*}ele")
        cadence = node.findtext(".//{*}cad")
        samples.append(
            (
                *project(lon, lat),
                time,
                float(elevation) if elevation else None,
                float(cadence) if cadence else None,
            )
        )
    if len(samples) < 2:
        raise ValueError("Too few samples")
    x0, y0, t0, *_ = samples[0]
    scale = 40075016.686 / 16384 / math.cosh(math.pi * (1 - sum(p[1] for p in samples) / len(samples) / 8192))
    distance = 0
    line = []
    for x, y, time, ele, cad in samples:
        a, b = (x - x0) * scale, (y - y0) * scale
        if line:
            distance += math.hypot(a - line[-1][0], b - line[-1][1])
        line.append([a, b, (time - t0).total_seconds(), distance, ele, cad])
    if not 1 <= distance <= 100000:
        raise ValueError("Select a local ride up to 100 km")
    return dict(focus=[x0, y0], size=scale, start=t0.timestamp(), line=line)


def corridor(data, atlas, survey=None, *, original=False):
    from shapely import LineString, Point, Polygon, box, STRtree, prepare, get_parts
    from shapely.affinity import affine_transform

    size = data["size"]
    x0, y0 = data["focus"]
    route = LineString([p[:2] for p in data["line"]])
    bounds = route.buffer(225)
    prepare(bounds)
    keys = set()
    for x, y, *_ in data["line"]:
        a, b = math.floor(x0 + x / size), math.floor(y0 + y / size)
        for i in range(-1, 2):
            for j in range(-1, 2):
                keys.add((a + i, b + j))
    if len(keys) > 256:
        raise ValueError("Select a shorter corridor")
    data["crossings"] = []
    names = []
    paths = []
    records = []
    credits = set()
    for a, b in sorted(keys):
        left, top = (a - x0) * size, (b - y0) * size
        if not bounds.intersects(box(left, top, left + size, top + size)):
            continue
        f = atlas / str(a) / f"{b}.atlas"
        if not f.is_file():
            continue
        raw = inflate(f.read_bytes(), 8 << 20, -15)
        src = json.loads(geometry.expand(raw, 8 << 20))
        if original and "pro" in src:
            raise ValueError("Expected original Qwen scenery, found a PRO overlay")
        tile = src["tile"]
        if (a, b) != (tile["x"], tile["y"]):
            raise ValueError("Atlas address mismatch")
        pro = src.get("pro", {})
        credit = src["credits"] + [tile["credit"]]
        credits.update(credit)
        clip = affine_transform(bounds, [1 / size, 0, 0, 1 / size, -left / size, -top / size])
        prepare(clip)

        def local(u, v):
            return left + u * size, top + v * size

        def inside(p):
            return clip.contains(Point(*p[:2]))

        attrs = {s["index"]: s for s in pro.get("streets", [])}
        roads = []
        for i, (kind, width, pts) in enumerate(src["ways"]):
            line = LineString(pts)
            if not clip.intersects(line):
                continue
            for part in get_parts(line.intersection(clip)):
                if part.geom_type != "LineString" or part.length * size < 0.1:
                    continue
                points = list(part.coords)
                if attrs.get(i, {}).get("name"):
                    names.append(attrs[i]["name"])
                    paths.append(LineString([local(*p) for p in points]))
                roads.append([kind, width, points])
        # GPS drift can put a crown peak or the camera on a trunk.
        trees = [p for p in src["trees"] if inside(p) and route.distance(Point(*local(*p[:2]))) > 1.5]
        lamps = [["street_lamp", *p] for p in src["lamps"] if inside(p)]
        solids = src["solids"]
        detail = survey / f"{a}-{b}.detailz" if survey else None
        if detail and detail.exists():
            solids = json.loads(inflate(detail.read_bytes(), 128 << 20))["solids"] or solids
        houses = []
        buildings = [obj for obj in tile["objects"] if obj["kind"] == "building"]

        def center(points):
            return tuple(sum(axis) / len(points) for axis in zip(*points))

        index = STRtree([Point(*center(obj["points"])) for obj in buildings])
        facades = {row["index"]: row for row in pro.get("facades", [])}
        paints = {id(obj): facades[i].get("paint") for i, obj in enumerate(tile["objects"]) if i in facades}
        for solid in solids:
            if not solid[0] or not solid[1] or not solid[2]:
                continue
            u, v, _ = center(solid[0])
            p = Point(u / 1e5, v / 1e5)
            if not clip.contains(p):
                continue
            dist = route.distance(Point(*local(p.x, p.y)))
            # Keep the recorded line intact. Raise the camera at covered
            # passages or GPS samples that land inside a surveyed footprint.
            if dist < 100 and len(solid[0]) >= 3:
                poly = Polygon([local(x / 1e5, y / 1e5) for x, y, _ in solid[0]]).buffer(0)
                if route.intersects(poly):
                    via = [
                        route.project(Point(c))
                        for part in get_parts(route.intersection(poly))
                        for c in part.coords
                    ]
                    if via:
                        data["crossings"].append([min(via), max(via)])
            near = index.query_nearest(p, max_distance=5 / size, all_matches=False)
            obj = buildings[near[0]] if len(near) else {}
            color = (solid[3] if len(solid) > 3 else None) or obj.get("color")
            houses.append([*solid[:3], color, paints.get(id(obj)), dist < 82])
        tile["objects"] = [
            obj
            for obj in tile["objects"]
            if obj["kind"] != "building" or (not houses and inside(center(obj["points"])))
        ]
        details = dict(ways=roads, look=src["look"], points=lamps, trees=trees, solids=houses)
        records.append(
            dict(
                x=a,
                y=b,
                ground=src.get("ground"),
                body=base64.b64encode(zlib.compress(encode(dict(tile=tile, details=details)), 6)).decode(),
            )
        )
    coords = {(t["x"], t["y"]) for t in records}
    road_index = STRtree(paths)
    for i, row in enumerate(data["line"]):
        x, y = row[:2]
        if (math.floor(x0 + x / size), math.floor(y0 + y / size)) not in coords:
            raise ValueError("GPX leaves the installed Atlas")
        p = Point(x, y)
        # Prefer parallel streets at crossings.
        before, after = data["line"][max(0, i - 1)], data["line"][min(len(data["line"]) - 1, i + 1)]
        dx, dy = after[0] - before[0], after[1] - before[1]

        def score(j):
            path = paths[j]
            t = path.project(p)
            a, b = path.interpolate(max(0, t - 6)), path.interpolate(t + 6)
            cross = abs(dx * (b.y - a.y) - dy * (b.x - a.x))
            return p.distance(path) + 12 * cross / max(1, math.hypot(dx, dy) * a.distance(b))

        candidates = road_index.query(p, predicate="dwithin", distance=27)
        row.append(names[min(candidates, key=score)] if len(candidates) else "")
    return records, credits


def add_qwen(data, atlas):
    """Keep replay metadata and the camera path fixed while swapping scenery."""
    # The corridor pass annotates samples and computes its own camera lifts.
    # Work on separate samples and never supply the PRO building survey here.
    route = dict(focus=data["focus"], size=data["size"], line=[row[:6] for row in data["line"]])
    original, credits = corridor(route, atlas, original=True)
    by_address = {(t["x"], t["y"]): t for t in original}
    previous = []
    for tile in data["tiles"]:
        other = by_address.get((tile["x"], tile["y"]))
        if other is None:
            raise ValueError("Original archive does not cover the whole replay corridor")
        if tile.get("ground") and tile["ground"] == other.get("ground"):
            del other["ground"]
            other["sharedGround"] = True
        previous.append(other)
    data["qwen"] = previous
    data["credits"] = sorted(set(data["credits"]) | credits)


def viewer(data, bundle, output):
    license_text = (bundle.parent / "node_modules/three/LICENSE").read_text()
    script = "/*\n" + license_text + "*/\n" + bundle.read_text()
    html = Path(__file__).with_suffix(".html").read_text()
    # User-controlled track and map text must never terminate a script tag.
    html = html.replace("__CODE__", script).replace("__DATA__", encode(data).decode().replace("<", r"\u003c"))
    with output.open("x", encoding="utf-8") as file:
        output.chmod(0o600)
        file.write(html)


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    for key in ("gpx", "atlas", "bundle", "output"):
        ap.add_argument(key, type=Path)
    ap.add_argument("--survey", type=Path)
    ap.add_argument("--credit")
    ap.add_argument("--title", default="Ride replay")
    ap.add_argument("--qwen", type=Path, help="Pre-PRO Atlas directory to compare")
    args = ap.parse_args()
    if args.survey and not args.credit:
        ap.error("Supply --credit for the survey")
    data = track(args.gpx)
    tiles, credits = corridor(data, args.atlas, args.survey)
    if args.credit:
        credits.add(args.credit)
    data.update(tiles=tiles, credits=sorted(credits), title=args.title)
    if args.qwen:
        add_qwen(data, args.qwen)
    viewer(data, args.bundle, args.output)
