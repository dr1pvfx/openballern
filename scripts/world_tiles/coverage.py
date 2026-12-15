"""Publish only the footprint of an explicitly selected public course collection."""

import argparse
import json
from pathlib import Path
import tempfile
import zlib


def roads(objects):
    """Generalize public road linework to a 64-step grid for the detail view."""
    paths = []
    for obj in objects:
        if obj["kind"] not in ("road", "cycleway"):
            continue
        points = []
        for u, v in obj["points"]:
            point = (round(u * 64), round(v * 64))
            if not points or points[-1] != point:
                points.append(point)
        if len(points) > 1:
            paths.append("M" + " ".join(f"{x} {y}" for x, y in points))
    return "".join(paths)


def base(resources):
    cells = sorted(tuple(map(int, path.stem.split("-")))
                   for path in (resources / "RSVE/Maps").glob("*.map") if path.stat().st_size)
    if not cells or any(len(c) != 2 or not all(0 <= n < 16384 for n in c) for c in cells):
        raise ValueError("Missing or invalid bundled map index")
    bundled = []
    for x, y in cells:
        raw = (resources / "RSVE/Maps" / f"{x}-{y}.map").read_bytes()
        tile = json.loads(zlib.decompress(raw, -15))
        if (tile["x"], tile["y"]) != (x, y):
            raise ValueError("Mismatched bundled map")
        bundled.append([x, y, roads(tile["objects"])])
    return dict(land=json.loads((resources / "Land.json").read_bytes()), bundled=bundled)


def read_cell(path, x, y):
    from .geometry import expand

    limit = 8 << 20
    decoder = zlib.decompressobj(-15)
    payload = decoder.decompress(path.read_bytes(), limit + 1)
    if len(payload) > limit or not decoder.eof or decoder.unused_data:
        raise ValueError("Bad Atlas archive")
    scene = json.loads(expand(payload, limit))
    tile = scene["tile"]
    if (scene["version"], tile["x"], tile["y"]) != (1, x, y) or len(tile["heights"]) != 4225:
        raise ValueError("Wrong or incomplete Atlas tile")
    return [x, y, len(scene["trees"]), sum(o["kind"] == "building" for o in tile["objects"]),
            roads(tile["objects"])]


def previews(catalog, collection):
    from .hotspots import course

    # No directory discovery. Only explicitly listed courses in a completed
    # export qualify. Don't copy notes, paths, tracks or worker metadata.
    routes, cells = [], {}
    for name, (country, category, _) in catalog.items():
        if not name or Path(name).name != name or '\\' in name:
            raise ValueError("Invalid public course name")
        points, keys = course(collection / "Routes" / (name + ".gpx"))
        for x, y in sorted(keys - cells.keys()):
            cells[x, y] = read_cell(collection / "Atlas" / str(x) / f"{y}.atlas", x, y)
        routes.append(dict(name=name, country=country, category=category,
                           metres=round(points[-1][3]), cells=sorted(keys)))
    return dict(routes=routes, tiles=sorted(cells.values()))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--public-catalog", type=Path)
    parser.add_argument("--collection", type=Path)
    args = parser.parse_args()
    if bool(args.public_catalog) != bool(args.collection):
        parser.error("Provide both a public catalog and its finished collection")
    if args.public_catalog:
        data = previews(json.loads(args.public_catalog.read_bytes()), args.collection)
    else:
        data = base(Path(__file__).resolve().parents[2] / "Resources")
    with tempfile.TemporaryDirectory(dir=args.output.parent) as temp:
        target = Path(temp) / "coverage"
        target.write_text(json.dumps(data, separators=(",", ":"), allow_nan=False), encoding="utf8")
        target.replace(args.output)


if __name__ == "__main__":
    main()
