"""Build low-poly neighbourhoods from local, licensed map snapshots."""

import argparse
from contextlib import closing
from functools import partial
import os
from pathlib import Path
import socket
import sys

from . import queue, ride
from .build import BASE, archive, encode
from .export import viewer
from .prepare import prepare


def keys(args):
    if args.mbtiles:
        with closing(archive(args.mbtiles)) as db:
            for x, row in db.execute("SELECT tile_column,tile_row FROM tiles WHERE zoom_level=14"):
                yield x, 16383 - row
    elif args.gpx:
        yield from BASE["regions"](args.gpx)
    else:
        yield from BASE["tile_list"](args.tiles)


def selected(db, tiles):
    if tiles:
        for x, y in BASE["tile_list"](tiles):
            row = db.execute("SELECT x,y,data FROM results WHERE x=? AND y=?", (x, y)).fetchone()
            if not row:
                raise ValueError(f"Tile {x}/{y} is incomplete")
            yield row
    else:
        yield from db.execute("SELECT x,y,data FROM results ORDER BY x,y")


def parser():
    cli = argparse.ArgumentParser(description=__doc__)
    subs = cli.add_subparsers(dest="op", required=True)
    for op in ("prepare", "seed", "serve", "worker", "run", "status", "retry", "export", "ride"):
        p = subs.add_parser(op)
        if op not in ("prepare", "worker"):
            p.add_argument("--db", type=Path, required=True)
        if op in ("worker", "serve"):
            p.add_argument("--port", type=int, default=9846, help="Coordinator loopback port")
        if op in ("seed", "worker", "run"):
            p.add_argument("--snapshot", required=True, help="Unique source + recipe revision")
        if op == "seed":
            group = p.add_mutually_exclusive_group(required=True)
            group.add_argument("--tiles", type=Path)
            group.add_argument("--demand", type=Path, help="Operator or local tile visit counts")
            group.add_argument("--gpx", type=Path, nargs="+")
            group.add_argument("--mbtiles", type=Path)
        if op in ("prepare", "export"):
            p.add_argument("--tiles", type=Path, required=op == "prepare")
            p.add_argument("--out", type=Path, required=True)
        if op == "ride":
            p.add_argument("--out", type=Path, required=True, help="Private Atlas directory")
            p.add_argument("--credits", type=Path, help="Attribution for local survey layers")
            p.add_argument("--legacy", action="store_true", help="Export for older game builds")
            p.add_argument("--replace", action="store_true", help="Refresh previously installed tiles")
        if op == "prepare":
            p.add_argument("--osm", type=Path)
            p.add_argument("--lod", type=Path, help="Directory of EPSG:25832 CityGML .gml files")
            p.add_argument("--canopy", type=Path)
        if op == "export":
            p.add_argument(
                "--bundle", type=Path, help="Write viewer HTML with bundled JS instead of game JSON"
            )
            p.add_argument(
                "--focus", type=float, nargs=2, metavar=("X", "Y"), help="Fractional zoom-14 coordinates"
            )
            p.add_argument("--route", type=Path)
            p.add_argument("--title", default="Local map")
            p.add_argument("--credits", type=Path)
        if op in ("worker", "run"):
            p.add_argument("--source", type=Path, required=True, help="Map cache or premade maps")
            p.add_argument("--mbtiles", type=Path, help="OpenMapTiles vector archive with TMS rows")
            p.add_argument("--details", type=Path)
            p.add_argument("--images", type=Path)
            p.add_argument("--model", help="Optional locally installed Ollama vision model")
            p.add_argument("--ollama-host", default="127.0.0.1")
            p.add_argument("--ollama-port", type=int, default=11434)
            p.add_argument("--credit", required=True)
            p.add_argument("--worker", default=socket.gethostname().split(".")[0])
            p.add_argument("--limit", type=int, default=0, help="Maximum claims, 0 to drain")
            p.add_argument("--watch", action="store_true", help="Wait for future work")
            p.add_argument("--delay", type=float, default=0, help="Seconds between jobs")
    return cli


def main():
    cli = parser()
    a = cli.parse_args()
    if a.op in ("serve", "worker"):
        token = os.environ.get("ATLAS_TOKEN", "")
        if len(token) < 32 or not token.isascii() or not token.isalnum():
            cli.error("Set ATLAS_TOKEN to a private random alphanumeric value of 32+ characters")
    if a.op == "prepare":
        prepare(BASE["tile_list"](a.tiles), a.out, a.osm, a.lod, a.canopy)
    elif a.op == "ride":
        written, skipped = ride.install(a.db, a.out, a.credits, a.replace, a.legacy)
        print(written, "Atlas tiles installed,", skipped, "already present")
    elif a.op == "seed" and a.demand:
        print(queue.seed_demand(a.db, a.snapshot, a.demand), "tiles added or reprioritized")
    elif a.op == "seed":
        print(queue.seed(a.db, a.snapshot, keys(a)), "new tiles")
    elif a.op == "serve":
        with closing(queue.database(a.db)), queue.server(a.db, token, a.port) as httpd:
            print("Listening on", httpd.server_address, flush=True)
            httpd.serve_forever()
    elif a.op in ("worker", "run"):
        if (
            a.limit < 0
            or not 0 <= a.delay <= 86400
            or not a.credit.isprintable()
            or not 1 <= len(a.credit.encode()) <= 240
            or a.credit.strip() != a.credit
        ):
            cli.error("Check limit, delay and credit (1–240 UTF-8 bytes)")
        if a.model and (not a.images or "cloud" in a.model.lower()):
            cli.error("Use a local model and supply --images")
        send = partial(queue.request, a.port, token) if a.op == "worker" else partial(queue.dispatch, a.db)
        queue.work(a, send)
    else:
        with closing(queue.database(a.db)) as db, db:
            if a.op == "retry":
                print(
                    db.execute("""UPDATE jobs SET attempts=0,state='ready',due=0,error=NULL
                                 WHERE state='failed'""").rowcount,
                    "requeued",
                )
            elif a.op == "status":
                print("Snapshot", db.execute("SELECT snapshot FROM dataset").fetchone()[0])
                for row in db.execute("SELECT state,count(*) FROM jobs GROUP BY state"):
                    print(*row)
                for row in db.execute("""SELECT worker,state,count(*) FROM jobs
                                      WHERE worker IS NOT NULL GROUP BY worker,state"""):
                    print(*row)
                for row in db.execute("SELECT x,y,error FROM jobs WHERE state='failed' LIMIT 20"):
                    print(*row)
            elif a.bundle:
                viewer(
                    selected(db, a.tiles),
                    a.out,
                    a.bundle,
                    a.title,
                    a.focus,
                    a.route,
                    a.credits.read_text() if a.credits else "",
                )
            else:
                a.out.mkdir(exist_ok=True, parents=True)
                for x, y, raw in selected(db, a.tiles):
                    tile = queue.valid_result(raw, x, y)
                    (a.out / f"game-{x}-{y}.json").write_bytes(encode(tile))


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(130)
