"""Extract ground rings and actual roof heights from Hamburg's LoD2-DE archive."""

import argparse
from collections import defaultdict
import json
from pathlib import Path
import re
import zipfile


def extract(keys, path, output):
    from lxml import etree
    from pyproj import Transformer

    to_grid = Transformer.from_crs(25832, 3857, always_xy=True)
    unit = 40075016.68557849 / 16384

    def project(x, y):
        u, v = to_grid.transform(x, y)
        return u / unit + 8192, 8192 - v / unit

    def surfaces(obj, kind):
        for part in obj.findall("./{*}boundedBy/{*}" + kind + "Surface"):
            for coords in part.findall(".//{*}exterior//{*}posList"):
                raw = list(map(float, coords.text.split()))
                if len(raw) >= 12 and len(raw) % 3 == 0:
                    yield list(zip(*[iter(raw)] * 3))[:-1]

    shapes = {"1000": "flat", "3100": "gabled", "3200": "hipped", "3300": "hipped", "3500": "pyramidal"}
    output.mkdir(exist_ok=True, parents=True)
    with zipfile.ZipFile(path) as archive:
        for name in archive.namelist():
            match = re.fullmatch(r"LoD2_32_(\d+)_(\d+)_1_HH.gml", name)
            if not match:
                continue
            e, n = (int(v) * 1000 for v in match.groups())
            a, b = project(e + 500, n + 500)
            if not any((int(a) + i, int(b) + j) in keys for i in (-1, 0, 1) for j in (-1, 0, 1)):
                continue
            pending = defaultdict(list)
            with archive.open(name) as stream:
                for _, node in etree.iterparse(
                    stream,
                    events=("end",),
                    tag="{*}cityObjectMember",
                    no_network=True,
                    resolve_entities=False,
                ):
                    for obj in node.iter("{*}Building", "{*}BuildingPart"):
                        ground = next(surfaces(obj, "Ground"), None)
                        if not ground:
                            continue
                        border = [project(x, y) for x, y, z in ground]
                        x, y = (int(sum(axis) / len(border)) for axis in zip(*border))
                        if (x, y) not in keys:
                            continue
                        levels = [z for roof in surfaces(obj, "Roof") for _, _, z in roof]
                        if not levels:
                            continue
                        height = max(levels) - min(z for _, _, z in ground)
                        if not 1 <= height <= 1000:
                            continue
                        tags = {
                            "height": str(round(height, 2)),
                            "roof:height": str(round(max(levels) - min(levels), 2)),
                        }
                        kind = shapes.get(obj.findtext("./{*}roofType"))
                        if kind:
                            tags["roof:shape"] = kind
                        ring = [[round(u - x, 7), round(v - y, 7)] for u, v in border]
                        pending[x, y].append([ring, tags])
                    node.clear()
                    while node.getprevious() is not None:
                        del node.getparent()[0]
            for (x, y), rows in pending.items():
                target = output / f"{x}-{y}.json"
                with target.open("a") as f:
                    for row in rows:
                        print(json.dumps(row, separators=(",", ":")), file=f)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("keys", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.output.exists():
        parser.error("Choose a fresh survey output folder")
    extract(set(map(tuple, json.loads(args.keys.read_bytes()))), args.archive, args.output)
