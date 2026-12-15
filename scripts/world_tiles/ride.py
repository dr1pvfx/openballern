"""Install completed Atlas cells without exporting worker state or a shareable map."""

from contextlib import closing
from pathlib import Path
import sqlite3
import tempfile
import zlib

from . import planet, queue
from .build import LOOKS, encode


def pack(x, y, raw, credit):
    if not (0 <= x < 16384 and 0 <= y < 16384):
        raise ValueError("Invalid tile address")
    result = queue.decode_result(raw, x, y)
    tile, details = result["tile"], result["details"]
    credits = []
    if details.get("source", "").isdigit():
        if details.get("ground"):
            credits.append(planet.IMAGERY)
        if details.get("canopy"):
            credits.append(planet.CANOPY)
    elif credit:
        credits.append(credit)
    elif any(details.get(k) for k in ("solids", "ways", "trees", "points", "ground")):
        raise ValueError("Supply the local survey and imagery attribution with --credits")
    look = details.get("look", [])
    if look:
        if len(look) != 4 or any(value not in LOOKS for value in look):
            raise ValueError("Unknown material classification")
        credits.append("Facade materials estimated from imagery by a local vision model.")
    if any(not c.isprintable() or len(c.encode()) > 2048 for c in credits):
        raise ValueError("Invalid survey credit")
    ways = []
    for kind, width, path, *_ in details.get("ways", []):
        kind = kind.removesuffix("_link")
        ways.append(["footway" if kind == "steps" else kind, width, path])
    lamps = [[u, v] for kind, u, v in details.get("points", []) if kind == "street_lamp"]
    payload = encode(dict(version=1, tile=tile, credits=credits, look=look, ways=ways, lamps=lamps,
                          solids=details.get("solids", []), trees=details.get("trees", []),
                          ground=details.get("ground")))
    compressor = zlib.compressobj(6, wbits=-15)
    data = compressor.compress(payload) + compressor.flush()
    if len(payload) > 8 << 20 or len(data) > 2 << 20:
        raise ValueError("Atlas tile exceeds the native scenery budget")
    return data


def install(path, out, credits=None, replace=False):
    """Read one result at a time. Never hold a SQLite snapshot across the whole export."""
    credit = " ".join(credits.read_text(encoding="utf-8-sig").split()) if credits else ""
    out.mkdir(mode=0o700, parents=True, exist_ok=True)
    written = skipped = 0
    with closing(sqlite3.connect(path.resolve().as_uri() + "?mode=ro", uri=True)) as db:
        cursor = (-1, -1)
        while True:
            batch = db.execute(
                "SELECT x,y FROM results WHERE (x,y) > (?,?) ORDER BY x,y LIMIT 512", cursor
            ).fetchall()
            if not batch:
                return written, skipped
            cursor = batch[-1]
            for x, y in batch:
                if type(x) is not int or type(y) is not int:
                    raise ValueError("Invalid tile address")
                folder = out / str(x)
                target = folder / f"{y}.atlas"
                if not replace and target.exists():
                    skipped += 1
                    continue
                (raw,) = db.execute("SELECT data FROM results WHERE x=? AND y=?", (x, y)).fetchone()
                write_cell(out, x, y, pack(x, y, raw, credit))
                written += 1


def write_cell(out, x, y, data):
    folder = out / str(x)
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=folder) as temp:
        tmp = Path(temp) / "tile"
        tmp.write_bytes(data)
        tmp.replace(folder / f"{y}.atlas")
