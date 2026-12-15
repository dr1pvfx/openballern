"""Plan a finite, private Atlas detail pass from local tracks, aggregate demand or street counts."""

import argparse
import json
import math
import os
from pathlib import Path

from . import queue, routes, traffic
from .build import BASE


def neighborhood(x, y):
    """Without track positions, protect the view from anywhere in the cell."""
    edge = max(abs(y - 8192), abs(y + 1 - 8192))
    meters = 40075016.686 / 16384 / math.cosh(math.pi * edge / 8192)
    radius = math.ceil(525 / meters)
    return {(i % 16384, j) for i in range(x - radius, x + radius + 1)
            for j in range(max(0, y - radius), min(16384, y + radius + 1))}


def select(counts, views, pins, sizes, budget, reserve, minimum):
    """Add entire views in popularity order. Only count fully covered visits."""
    if min(budget, reserve, minimum) <= 0:
        raise ValueError("Budget, reserve and minimum visits must be positive")

    def cost(tiles):
        return sum(sizes.get(key, reserve) for key in tiles)

    active = set(pins)
    used = cost(active)
    if used > budget:
        raise ValueError("Pinned tiles exceed the planning budget")
    candidates = active.copy()
    skipped = 0
    for cell in sorted(counts, key=lambda key: (-counts[key], key)):
        view = views[cell]
        candidates.update(view)
        if counts[cell] < minimum:
            continue
        extra = cost(view - active)
        if used + extra <= budget:
            active.update(view)
            used += extra
        else:
            skipped += 1
    covered = sum(n for cell, n in counts.items() if views[cell] <= active)
    report = dict(min_visits=minimum, budget_bytes=budget, reserve_per_unknown=reserve,
                  planned_bytes=used, known_tiles=len(active.intersection(sizes)),
                  candidate_tiles=len(candidates), active_tiles=len(active), pinned_tiles=len(pins),
                  deferred_tiles=len(candidates - active), views_over_budget=skipped,
                  total_visits=sum(counts.values()), covered_visits=covered)
    return sorted(active), sorted(candidates - active), report


def available(active, counts, views, pins, sizes):
    """Only list complete camera views and complete pin sets present on disk."""
    present = set(active).intersection(sizes)
    ready = set(pins) if pins <= present else set()
    visits = 0
    for cell, view in views.items():
        if view <= present:
            ready.update(view)
            visits += counts[cell]
    return sorted(ready), visits


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--tracks", type=Path, nargs="+", help="Private GPX, FIT, TCX or export ZIP")
    source.add_argument("--demand", type=Path, help="Operator snapshot of outstanding visits")
    source.add_argument("--traffic", type=Path, help="Local GeoJSON street counts for one period")
    parser.add_argument("--field", help="Traffic count property on each road segment")
    parser.add_argument("--credits", type=Path, help="Source, period, license and attribution for street counts")
    parser.add_argument("--min-rider-km", type=int, help="Minimum estimated rider-km per traffic cell")
    parser.add_argument("--pin", type=Path, help="Always include these camera-buffered [x,y] pairs")
    parser.add_argument("--atlas", type=Path, help="Measure existing compact files in this Atlas")
    parser.add_argument("--min-visits", type=int, help="Minimum visits per cell (default 3)")
    parser.add_argument("--budget-mib", type=int, required=True)
    parser.add_argument("--reserve-kib", type=int, required=True, help="Estimated bytes per missing tile in KiB")
    parser.add_argument("--out", type=Path, required=True, help="New private directory")
    args = parser.parse_args()
    views = {}
    if args.traffic:
        if not args.field or not args.credits or args.min_visits is not None:
            parser.error("Provide --field and --credits for traffic, use --min-rider-km for the cutoff")
        credit = args.credits.read_text(encoding="utf8").strip()
        if not credit:
            parser.error("Missing traffic attribution")
        minimum = 1 if args.min_rider_km is None else args.min_rider_km
        counts, features = traffic.read(args.traffic, args.field)
    elif args.field or args.credits or args.min_rider_km is not None:
        parser.error("Street count options require --traffic")
    elif args.tracks:
        rows, stats = routes.read(args.tracks, demand=True, footprints=views)
        if not rows or stats.get("unreadable"):
            parser.error("Provide readable GPS tracks and install fitdecode and defusedxml")
    else:
        rows = queue.demand_list(args.demand)
    if not args.traffic:
        minimum = 3 if args.min_visits is None else args.min_visits
        counts = {(r["x"], r["y"]): r["pending"] for r in rows}
    if not args.tracks:
        views = {key: neighborhood(*key) for key in counts}
    pins = set(BASE["tile_list"](args.pin)) if args.pin else set()
    sizes = {}
    if args.atlas:
        if not args.atlas.is_dir():
            parser.error("Expected an Atlas directory")
        candidates = pins.copy()
        for view in views.values():
            candidates.update(view)
        for x, y in candidates:
            path = args.atlas / str(x) / f"{y}.atlas"
            if path.is_file() and (size := path.stat().st_size) > 0:
                sizes[x, y] = size

    active, deferred, report = select(counts, views, pins, sizes, args.budget_mib << 20,
                                      args.reserve_kib << 10, minimum)
    report["source"] = "tracks" if args.tracks else "pending"
    outputs = {"active": active, "deferred": deferred, "report": report}
    if args.atlas:
        ready, visits = available(active, counts, views, pins, sizes)
        outputs["ready"] = ready
        outputs["missing"] = sorted(set(active).difference(sizes))
        report.update(ready_tiles=len(ready), ready_visits=visits,
                      ready_bytes=sum(sizes[key] for key in ready))
    if args.traffic:
        baseline = sum(score for key, score in counts.items() if views[key] <= pins)
        report.update(source="traffic", credits=credit, field=args.field, features=features,
                      counted_cells=len(counts), additional_tiles=len(active) - len(pins),
                      pinned_rider_km=round(baseline, 3))
        for key in ("min", "total", "covered", "ready"):
            if key + "_visits" in report:
                report[key + "_rider_km"] = round(report.pop(key + "_visits"), 3)
        # Keep the supplemental queue disjoint from any existing pinned job list.
        outputs["additional"] = sorted(set(active) - pins - sizes.keys())
    args.out.mkdir(mode=0o700)
    for name, value in outputs.items():
        with (args.out / f"{name}.json").open("x", encoding="utf8") as file:
            json.dump(value, file, indent=2 if name == "report" else None)
    print(json.dumps(report))


if __name__ == "__main__":
    os.umask(0o077)
    main()
