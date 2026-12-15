"""Read only track positions from local GPX, FIT, TCX or Strava archive files."""

import argparse
from collections import Counter
import csv
import gzip
import io
import json
import math
import os
from pathlib import Path
import zipfile

from .prepare import project


def coverage(points, margin=525):
    """Cover the ride camera, including sparse samples, without bridging GPS gaps."""
    previous = None
    seen = set()
    for point in points:
        if point is None:
            previous = None
            continue
        lon, lat = point
        if not (-180 <= lon <= 180 and abs(lat) <= 85.051128) or lon == lat == 0:
            previous = None
            continue
        x, y = project(lon, lat)
        scale = 40075016.686 * math.cos(math.radians(lat)) / 16384
        r = min(0.499, margin / scale)
        a, b = previous or (x, y)
        dx, dy = math.remainder(x - a, 16384), y - b
        previous = x, y
        distance = math.hypot(dx, dy) * scale
        if distance > 2000:
            a, b, dx, dy, distance = x, y, 0, 0, 0
        steps = max(1, math.ceil(distance / 25))
        for i in range(1, steps + 1):
            u, v = a + dx * i / steps, b + dy * i / steps
            for j in range(math.floor(v - r), math.floor(v + r) + 1):
                for k in range(math.floor(u - r), math.floor(u + r) + 1):
                    if 0 <= j < 16384:
                        seen.add((k % 16384, j))
    return seen


def positions(name, data):
    if name.endswith(".fit"):
        import fitdecode

        with fitdecode.FitReader(io.BytesIO(data)) as reader:
            for frame in reader:
                if not isinstance(frame, fitdecode.FitDataMessage):
                    continue
                if frame.name in ("session", "sport"):
                    if frame.get_value("sub_sport", fallback=None) in ("virtual_activity", "indoor_cycling"):
                        raise VirtualRide()
                if frame.name == "record":
                    x = frame.get_value("position_long", fallback=None)
                    y = frame.get_value("position_lat", fallback=None)
                    if x is not None and y is not None:
                        yield x * 180 / 2**31, y * 180 / 2**31
        return

    from defusedxml import ElementTree as ET

    root = ET.fromstring(data)
    if "zwift" in root.get("creator", "").lower():
        raise VirtualRide()
    for p in root.iter():
        kind = p.tag.rsplit("}", 1)[-1]
        if kind in ("Track", "trkseg", "rte"):
            yield None
        elif kind in ("trkpt", "rtept"):
            yield float(p.get("lon")), float(p.get("lat"))
        elif kind == "Position":
            yield float(p.findtext("{*}LongitudeDegrees")), float(p.findtext("{*}LatitudeDegrees"))


class VirtualRide(Exception):
    pass


def read(paths, *, demand=False):
    counts, stats = Counter(), Counter()
    limit = 64 << 20

    def track(name, stream):
        try:
            if name.endswith(".gz"):
                stream = gzip.GzipFile(fileobj=stream)
                name = name[:-3]
            data = stream.read(limit + 1)
            if len(data) > limit:
                raise ValueError("Oversize track")
            cells = coverage(positions(name, data), 0 if demand else 525)
        except VirtualRide:
            stats["virtual"] += 1
        except Exception:
            stats["unreadable"] += 1
        else:
            stats["tracks" if cells else "without_gps"] += 1
            counts.update(cells)

    for path in paths:
        if path.suffix.lower() != ".zip":
            with path.open("rb") as stream:
                track(path.name.lower(), stream)
            continue
        with zipfile.ZipFile(path) as archive:
            excluded = set()
            for item in archive.infolist():
                if Path(item.filename).name.lower() == "activities.csv" and item.file_size <= limit:
                    with archive.open(item) as raw:
                        rows = csv.DictReader(io.TextIOWrapper(raw, "utf-8-sig"))
                        for row in rows:
                            sport = (row.get("Activity Type") or "").lower()
                            if "virtual" in sport or "indoor" in sport:
                                excluded.add(Path(row.get("Filename") or "").name.lower())
            for item in archive.infolist():
                name = item.filename.lower()
                if not {"activities", "routes"}.intersection(Path(name).parts):
                    continue
                if not name.removesuffix(".gz").endswith((".fit", ".tcx", ".gpx")):
                    continue
                if Path(name).name in excluded:
                    stats["virtual"] += 1
                    continue
                with archive.open(item) as stream:
                    track(name, stream)
    stats["cells"] = len(counts)
    ordered = sorted(counts, key=lambda p: (-counts[p], p))
    if demand:
        return [dict(x=x, y=y, visits=counts[x, y], pending=counts[x, y]) for x, y in ordered], dict(stats)
    return ordered, dict(stats)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="+")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--demand", action="store_true", help="Rank traversed cells once per track without a camera margin")
    args = parser.parse_args()
    cells, stats = read(args.paths, demand=args.demand)
    print(json.dumps(stats))
    if not cells or stats.get("unreadable"):
        parser.error("Provide readable GPS tracks and install fitdecode and defusedxml")
    with args.out.open("x", encoding="utf8") as output:
        json.dump(cells, output)


if __name__ == "__main__":
    os.umask(0o077)
    main()
