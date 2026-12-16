"""Partition regional street surveys into private z14 inputs for the PRO pass."""

import argparse
import json
from pathlib import Path

from .prepare import project, road

FURNITURE = {"street_lamp", "bus_stop", "bollard", "bench", "bicycle_parking", "waste_basket", "post_box"}
BUILDING = (
    "building",
    "building:levels",
    "building:material",
    "building:colour",
    "roof:shape",
    "roof:height",
    "roof:colour",
    "height",
)


def extract(keys, path, output):
    import osmium
    from shapely import box, LineString, get_parts

    tiles = {key: dict(ways=[], points=[], houses=[]) for key in keys}
    tag_filter = osmium.filter.KeyFilter("highway", "barrier", "natural", "amenity", "building", "railway")
    reader = osmium.FileProcessor(path).with_locations().with_filter(tag_filter)
    for item in reader:
        if item.is_node():
            x, y = project(item.location.lon, item.location.lat)
            tile = tiles.get((int(x), int(y)))
            if tile is None:
                continue
            kind = item.tags.get("highway") or item.tags.get("barrier") or item.tags.get("amenity")
            if item.tags.get("natural") == "tree":
                kind = "tree"
            if kind in FURNITURE or kind == "tree":
                tile["points"].append([kind, round(x % 1, 7), round(y % 1, 7)])
            continue
        if not item.is_way() or not item.nodes:
            continue
        tags = item.tags
        first = item.nodes[0].location
        if "building" in tags:
            if not first.valid() or not item.is_closed():
                continue
            u, v = project(first.lon, first.lat)
            if (int(u), int(v)) not in tiles:
                continue
            props = {k: tags[k][:40] for k in BUILDING if k in tags}
            if len(props) == 1 and props["building"] == "yes":
                continue
            ring = [project(p.lon, p.lat) for p in item.nodes if p.location.valid()][:-1]
            if len(ring) < 3:
                continue
            x, y = (int(sum(axis) / len(ring)) for axis in zip(*ring))
            if (x, y) in tiles:
                xy = [[round(a - x, 7), round(b - y, 7)] for a, b in ring]
                tiles[x, y]["houses"].append([xy, props])
            continue
        style = road(tags)
        if tags.get("railway") in ("rail", "tram", "light_rail") and tags.get("tunnel") != "yes":
            style = ("rail", 1.5)
        if not style:
            continue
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
                    if line.geom_type != "LineString" or line.length < 0.00005:
                        continue
                    uv = [[round(a - x, 7), round(b - y, 7)] for a, b in line.coords]
                    tiles[x, y]["ways"].append(
                        [
                            *style,
                            uv,
                            tags.get("name", "")[:48],
                            tags.get("surface", ""),
                            tags.get("bridge", "no") != "no",
                        ]
                    )
    output.mkdir(exist_ok=True, parents=True)
    for (x, y), data in tiles.items():
        if any(data.values()):
            (output / f"{x}-{y}.json").write_text(json.dumps(data, separators=(",", ":")))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("keys", type=Path)
    parser.add_argument("extract", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    extract(set(map(tuple, json.loads(args.keys.read_bytes()))), args.extract, args.output)
