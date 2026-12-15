"""Build an offline Atlas capacity planner. No coordinator or network access."""

import argparse
import base64
import json
import os
from pathlib import Path
import statistics

SIZE = 1 << 14
BINS = 256


def scope(path, roads=False, size=SIZE, bins=BINS):
    """Count touched cells once per layer. Coarse counts drive the overview."""
    import numpy as np
    from rasterio.features import rasterize
    from rasterio.transform import from_bounds
    from rasterio.warp import transform_geom

    if size % bins or not 1 <= size // bins < 256:
        raise ValueError("Invalid overview size")
    end = 20037508.342789244
    items = json.loads(path.read_bytes())["features"]
    shapes = (
        transform_geom("EPSG:4326", "EPSG:3857", f["geometry"])
        for f in items if not roads or f["properties"]["featurecla"] == "Road"
    )
    grid = rasterize(shapes, out_shape=(size, size), dtype="uint8", all_touched=True,
                     transform=from_bounds(-end, -end, end, end, size, size))
    width = size // bins
    blocks = grid.reshape(bins, width, bins, width).sum(axis=(1, 3), dtype="uint32")
    return {"count": int(blocks.sum()), "bins": base64.b64encode(blocks.astype("<u2").tobytes()).decode()}


def sample(atlas, demand):
    data = {}
    if atlas:
        sizes = sorted(p.stat().st_size for p in atlas.glob("*/*.atlas") if p.is_file())
        if not sizes:
            raise ValueError("No Atlas files")
        data.update(files=len(sizes), mean=round(statistics.mean(sizes)), p95=sizes[(95*len(sizes)-1)//100])
    if demand:
        from .queue import demand_list

        rows = demand_list(demand)
        if rows:
            total = sum(r["pending"] for r in rows)
            data["interest"] = [[n, round(100 * sum(r["pending"] for r in rows[:n])/total, 1)]
                                for n in (10, 25, 50, 100, 200) if n <= len(rows)]
            data.update(areas=len(rows), visits=total)
    return data


def write(out, data):
    template = Path(__file__).with_name("planner.html").read_text(encoding="utf8")
    template = template.replace("__CAPACITY__", Path(__file__).with_name("capacity.js").read_text(encoding="utf8"))
    with out.open("x", encoding="utf8") as file:
        file.write(template.replace("__INVENTORY__", json.dumps(data).replace("<", r"\u003c")))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--atlas", type=Path)
    parser.add_argument("--demand", type=Path)
    parser.add_argument("--land", type=Path, help="Natural Earth 1:10m land GeoJSON")
    parser.add_argument("--roads", type=Path, help="Natural Earth 1:10m roads GeoJSON")
    args = parser.parse_args()
    if bool(args.land) != bool(args.roads):
        parser.error("Provide both land and roads for global estimates")
    data = sample(args.atlas, args.demand)
    if args.land:
        data.update(land=scope(args.land), roads=scope(args.roads, roads=True))
    write(args.out, data)


if __name__ == "__main__":
    os.umask(0o077)
    main()
