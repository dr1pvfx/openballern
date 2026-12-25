#!/usr/bin/env python3
"""Build the bundled Grand Prix course centre lines from pinned public datasets.

Run at the repo root. Only the Python 3 standard library and curl are needed.
Source archives are cached in dist/grand-prix-layouts. No network is used by --check.
See Resources/GrandPrix/Layouts-LICENSE.md for credits and processing notes.
"""

import argparse
import cmath
import csv
import hashlib
import json
import math
from pathlib import Path
import re
import subprocess
import tarfile

DEST = Path("Resources/GrandPrix/layouts.json")
CACHE = Path("dist/grand-prix-layouts")
ANCHORS = Path(__file__).with_name("grand-prix-layouts-anchors.csv")
OSM = Path(__file__).with_name("grand-prix-layouts-osm.json")
SOURCES = {
    "f1db.tar.gz": (
        "https://github.com/f1db/f1db/releases/download/v2026.23.0/f1db-json-splitted.tgz",
        "1c14e12af9a6f8c9593eb067713a868a4dd2ce8d3a6bd9a704bfa212a28e35ad",
    ),
    "source.tar.gz": (
        "https://codeload.github.com/julesr0y/f1-circuits-svg/tar.gz/8bc9b046249926d738bc83078d5592ad8303b0ba",
        "0b33879388df3c3977a4f7fbb7a2cbd73ea293d1c17fe7c0cff3e26bc355f594",
    ),
    "geo.json": (
        "https://raw.githubusercontent.com/bacinger/f1-circuits/fda4a2f74728fa033c81ba8d3b628966a4a095d2/f1-circuits.geojson",
        "71b8ca6b456994c34320f39c1f5682a09cab87f632e4eb3f5b318106ba609c63",
    ),
}
METRES = math.pi * 6_371_008.8 / 180
# Correspondence between venue slugs and the pinned GeoJSON feature IDs.
GEO = {
    "austin": "us-2012",
    "bahrain": "bh-2002",
    "baku": "az-2016",
    "buenos-aires": "ar-1952",
    "catalunya": "es-1991",
    "estoril": "pt-1972",
    "hockenheimring": "de-1932",
    "hungaroring": "hu-1986",
    "imola": "it-1953",
    "indianapolis": "us-1909",
    "interlagos": "br-1940",
    "istanbul": "tr-2005",
    "jacarepagua": "br-1977",
    "jeddah": "sa-2021",
    "kyalami": "za-1961",
    "las-vegas": "us-2023",
    "lusail": "qa-2004",
    "madring": "es-2026",
    "magny-cours": "fr-1960",
    "marina-bay": "sg-2008",
    "melbourne": "au-1953",
    "mexico-city": "mx-1962",
    "miami": "us-2022",
    "monaco": "mc-1929",
    "montreal": "ca-1978",
    "monza": "it-1922",
    "mugello": "it-1914",
    "nurburgring": "de-1927",
    "paul-ricard": "fr-1969",
    "portimao": "pt-2008",
    "sepang": "my-1999",
    "shanghai": "cn-2004",
    "silverstone": "gb-1948",
    "sochi": "ru-2014",
    "spa-francorchamps": "be-1925",
    "spielberg": "at-1969",
    "suzuka": "jp-1962",
    "watkins-glen": "us-1956",
    "yas-marina": "ae-2009",
    "zandvoort": "nl-1948",
}
NAMES = {
    "aida": "Aida · Okayama",
    "austin": "Austin · COTA",
    "buenos-aires": "Buenos Aires",
    "bugatti": "Le Mans · Bugatti",
    "catalunya": "Barcelona-Catalunya",
    "dallas": "Dallas · Fair Park",
    "east-london": "East London",
    "imola": "Imola",
    "interlagos": "Interlagos",
    "jacarepagua": "Jacarepaguá",
    "marina-bay": "Singapore · Marina Bay",
    "melbourne": "Melbourne · Albert Park",
    "mexico-city": "Mexico City",
    "montreal": "Montréal",
    "porto": "Porto · Boavista",
    "sochi": "Sochi",
    "spielberg": "Spielberg",
    "yeongam": "Yeongam",
    "las-vegas": "Las Vegas Strip",
}
SPECIAL = {
    "nurburgring-1": "Nürburgring · Nordschleife",
    "monza-2": "Monza · Combined",
    "bahrain-3": "Sakhir · Outer",
    "bahrain-2": "Bahrain · Endurance",
    "indianapolis-1": "Indianapolis · Oval",
    "indianapolis-2": "Indianapolis · Road",
}


def source(name):
    url, digest = SOURCES[name]
    file = CACHE / name
    if not file.exists() or hashlib.sha256(file.read_bytes()).hexdigest() != digest:
        file.parent.mkdir(parents=True, exist_ok=True)
        data = subprocess.check_output(["curl", "--retry", "2", "-fsSL", url])
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError(f"Unexpected data from {url}")
        file.write_bytes(data)
    return file


def pairs(points):
    return zip(points, points[1:] + points[:1])


def perimeter(points):
    return sum(abs(a - b) for a, b in pairs(points))


def oriented(points, clockwise):
    # Positive signed area is clockwise when z points south.
    area = sum((a.conjugate() * b).imag for a, b in pairs(points))
    if (area > 0) != clockwise:
        return [points[0]] + points[:0:-1]
    return points


def rotate(points, at):
    best = None
    for i, (a, b) in enumerate(pairs(points)):
        if a == b:
            continue
        p = a + (b - a) * min(1, max(0, ((at - a) / (b - a)).real))
        if best is None or abs(p - at) < best[0]:
            best = abs(p - at), i, p
    _, i, p = best
    return [p] + points[i + 1 :] + points[: i + 1]


def line_svg(body):
    # The pinned 500x500 minimal outlines have explicit absolute moves,
    # straight lines and cubic Beziers. Retain the original curve shape.
    paths = []
    raw = re.search(r' d="([^"]+)', body.decode())[1]
    for part in re.findall("M([^Z]+)Z", raw):
        points = []
        for cmd, args in re.findall("([MLC])([^MLC]+)", "M" + part):
            vals = list(map(float, args.split()))
            if cmd == "C":
                a, b = points[-1], complex(*vals[:2])
                c, d = complex(*vals[2:4]), complex(*vals[4:])
                n = max(3, math.ceil((abs(a - b) + abs(b - c) + abs(c - d)) / 2))
                for i in range(1, n + 1):
                    t = i / n
                    points.append(
                        (1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t * t * c + t**3 * d
                    )
            else:
                points.append(complex(*vals))
        if points[0] == points[-1]:
            points.pop()
        paths.append(points)
    return paths


def trace(key, paths):
    # The second SVG subpath is a hole for Monza and the Nordschleife.
    if len(paths) == 1 or key == "nurburgring-1":
        return paths[0]
    if key == "monza-2":
        # Monza combined. The filled diagram changes from the road course
        # to the banked oval at the bridge. Drive straight through twice,
        # switching courses on the parallel start lanes instead.
        path = paths[0]
        assert len(path) == 1020
        return path[:181] + path[558:187:-1] + path[563:]
    # Suzuka's second lobe is a separate contour. Stitch it across the
    # bridge, reversing the lobe to follow the figure of eight.
    assert key.startswith("suzuka-")
    a, b = paths[0], paths[1][::-1]
    _, i, j = min((abs(p - q), i, j) for i, p in enumerate(a) for j, q in enumerate(b))
    return a[i:] + a[:i] + b[j:] + b[:j]


def seasons(years):
    spans = []
    for year in sorted(set(years)):
        if spans and spans[-1][-1] == year - 1:
            spans[-1].append(year)
        else:
            spans.append([year])
    return ",".join(str(a[0]) if len(a) == 1 else f"{a[0]}-{a[-1]}" for a in spans)


def course(key, venue, paths, geo, osm, anchor, length, clockwise):
    lat, lon = venue["latitude"], venue["longitude"]
    k = METRES * math.cos(math.radians(lat))

    def local(point):
        return complex((point[0] - lon) * k, (lat - point[1]) * METRES)

    # Work in the same east/south tangent plane as the scenery. The
    # control points place the original 500 x 500 drawing in this plane.
    method = anchor["source"]
    if method == "bacinger":
        points = list(map(local, geo[GEO[key.rsplit("-", 1)[0]]]["geometry"]["coordinates"]))
    elif method == "osm":
        points = [local(p) for way in osm[key] for p in way["coordinates"]]
        # The Korean source way has one overlapping point at its seam.
        if points[1] == points[-1]:
            points.pop(0)
    else:
        path = trace(key, paths)
        if method == "unregistered":
            scale, offset = length / perimeter(path), 0
        else:
            assert method == "drawing"
            scale = complex(float(anchor["east"]), float(anchor["south"]))
            offset = complex(float(anchor["x"]), float(anchor["z"]))
        points = [(p - 250 - 250j) * scale + offset for p in path]
    if anchor["startX"]:
        start = complex(float(anchor["startX"]), float(anchor["startZ"]))
        points = rotate(points, start)
    points = oriented(points, clockwise)
    # Centre the final projection on the grid stripe, preserving positions.
    x, z = points[0].real, points[0].imag
    mapped = method != "unregistered"
    if mapped:
        lat -= z / METRES
        lon += x / k
    stretch = METRES * math.cos(math.radians(lat)) / k
    return lon, lat, mapped, [complex((p.real - x) * stretch, p.imag - z) for p in points]


def regular(points, step):
    # Arc-length sampling avoids tiny segments and excessive corner density.
    length = perimeter(points)
    count = round(length / step)
    distance, i = 0, 0
    out = []
    for a, b in pairs(points):
        span = abs(a - b)
        while i < count and length * i / count < distance + span:
            out.append(a + (b - a) * ((length * i / count - distance) / span))
            i += 1
        distance += span
    return out


def compact(points):
    # Round sharp joins in city drawings while leaving long straights intact.
    p = regular(points, 1.5)
    for _ in range(3):
        q = p + p[:4]
        p = [
            (a + 4 * b + 6 * c + 4 * d + e) / 16
            for a, b, c, d, e in zip(p[-2:] + p, p[-1:] + p, p, q[1:], q[2:])
        ]
    # Remove redundant knots with at most 18 cm chord error. Retain the
    # exact start and sample at least every 15 m for spline interpolation.
    p = [a - p[0] for a in p] + [0j]
    out = []
    i = 0
    while i < len(p) - 1:
        a = p[i]
        out.append([round(a.real, 1), round(a.imag, 1)])
        j = i + 1
        while j < len(p) - 1 and j - i < 10:
            b = p[j + 1] - a
            if abs(b) < 1 or any(abs(((v - a) / b).imag) * abs(b) > 0.18 for v in p[i + 1 : j + 1]):
                break
            j += 1
        i = j
    return out


def read_inputs():
    with tarfile.open(source("f1db.tar.gz")) as db:

        def table(name):
            return json.load(db.extractfile(f"package/data/f1db-{name}.json"))

        countries = {c["id"]: c["name"] for c in table("countries")}
        venues = {c["id"].replace("sirius", "sochi"): c for c in table("circuits")}
        layouts = {c["id"].replace("sirius", "sochi"): c for c in table("circuits-layouts")}
        races = table("races")
    with tarfile.open(source("source.tar.gz")) as originals:
        drawings = {
            Path(m.name).stem: line_svg(originals.extractfile(m).read())
            for m in originals
            if m.isfile() and "/circuits/minimal/black/" in m.name
        }
    geo = {c["properties"]["id"]: c for c in json.loads(source("geo.json").read_bytes())["features"]}
    assert set(drawings) == set(layouts)
    return countries, venues, layouts, races, drawings, geo


def read_anchors():
    with ANCHORS.open(encoding="utf-8", newline="") as f:
        return {r["id"]: r for r in csv.DictReader(f)}


def build():
    countries, venues, layouts, races, drawings, geo = read_inputs()
    anchors = read_anchors()
    assert set(anchors) == set(layouts)
    osm = json.loads(OSM.read_bytes())
    assert set(osm) == {key for key, row in anchors.items() if row["source"] == "osm"}
    assert len(races) == 1172
    assert {r["circuitLayoutId"] for r in races} == {v["id"] for v in layouts.values()}
    result = []
    for key, layout in layouts.items():
        venue = key.rsplit("-", 1)[0]
        c = venues[venue]
        events = sorted(
            (r for r in races if r["circuitLayoutId"] == layout["id"]), key=lambda r: r["year"]
        )
        last = events[-1]
        length = round(last["courseLength"] * 1000)
        clockwise = last["direction"] == "CLOCKWISE"
        # These venues reversed direction when switching to the later layout.
        # Race records inherit the venue's current direction.
        if key in ("indianapolis-1", "kyalami-1"):
            clockwise = not clockwise
        lon, lat, mapped, points = course(
            key, c, drawings[key], geo, osm, anchors[key], length, clockwise
        )
        result.append(
            dict(
                id="gp" + key.replace("-", ""),
                venue=venue,
                name=SPECIAL.get(key, NAMES.get(venue, c["name"])),
                country=countries[c["countryId"]],
                seasons=seasons(r["year"] for r in events),
                length=length,
                lat=round(lat, 7),
                lon=round(lon, 7),
                mapped=mapped,
                points=compact(points),
            )
        )
    return result


def intersections(points):
    # With all edges <= 16 m, the two start points of any crossing edges
    # are in adjacent 32 m cells. Exclude adjacent and seam-sharing edges.
    cells = {}
    count = 0
    for i, (a, b) in enumerate(pairs(points)):
        x, z = math.floor(a.real / 32), math.floor(a.imag / 32)
        for u in range(x - 1, x + 2):
            for v in range(z - 1, z + 2):
                for j, c, d in cells.get((u, v), []):
                    if i - j in (1, len(points) - 1):
                        continue
                    # Transform AB to the unit interval on the real axis.
                    p, q = (c - a) / (b - a), (d - a) / (b - a)
                    if (p.imag < 0) != (q.imag < 0):
                        crossing = p.real - p.imag * (q.real - p.real) / (q.imag - p.imag)
                        count += 0 <= crossing < 1
        cells.setdefault((x, z), []).append((i, a, b))
    return count


def check(rows):
    anchors = {"gp" + k.replace("-", ""): v for k, v in read_anchors().items()}
    assert len(rows) == len(anchors) == 160
    assert set(r["id"] for r in rows) == set(anchors)
    assert len(set(r["venue"] for r in rows)) == 78
    assert sum("2026" in r["seasons"] for r in rows) == 23
    assert len({tuple(map(tuple, r["points"])) for r in rows}) == len(rows)
    assert sum(r["length"] for r in rows) == 841869
    for r in rows:
        key = r["id"]
        assert r["mapped"] == (anchors[key]["source"] != "unregistered"), key
        assert -90 <= r["lat"] <= 90 and -180 <= r["lon"] <= 180, key
        assert r["venue"] and r["name"] and r["country"] and r["seasons"], key
        path = [complex(*p) for p in r["points"]]
        assert path[0] == 0 and len(path) > 10, key
        assert 0.90 < perimeter(path) / r["length"] < 1.10, key
        edges = [b - a for a, b in pairs(path)]
        assert all(0.75 < abs(e) < 16 for e in edges), key
        assert all(abs(cmath.phase(a / b)) < math.pi / 4 for a, b in pairs(edges)), key
        assert intersections(path) == int(key in {"gpmonza2", "gpsuzuka1", "gpsuzuka2"}), key
    print(
        len(rows),
        "layouts",
        sum(r["length"] for r in rows),
        "m",
        sum(r["mapped"] for r in rows),
        "registered",
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    if args.check:
        check(json.loads(DEST.read_bytes()))
    else:
        courses = build()
        check(courses)
        DEST.parent.mkdir(parents=True, exist_ok=True)
        DEST.write_text(
            "[\n"
            + ",\n".join(json.dumps(c, ensure_ascii=False, separators=(",", ":")) for c in courses)
            + "\n]\n",
            encoding="utf-8",
        )
