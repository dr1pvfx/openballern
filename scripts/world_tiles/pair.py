"""Offline division of a spiral between one existing host and a new route worker."""

from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3

from . import spiral


def index_of(origin, cell, size=16384):
    """Inverse of next_cell, including its half-open longitude interval."""
    x = (cell[0] - origin[0] + size // 2) % size - size // 2
    y = cell[1] - origin[1]
    r = max(abs(x), abs(y))
    if not r:
        return 0
    start = (2 * r - 1) ** 2
    if x == r and y > -r:
        return start + r - 1 + y
    if y == r:
        return start + 3 * r - 1 - x
    if x == -r:
        return start + 5 * r - 1 - y
    return start + 7 * r - 1 + x


def assignment(origin, cursor, priority):
    # All earlier indices are already finished on the original machine.
    cells = []
    seen = set()
    for x, y in priority:
        if not all(type(v) is int and 0 <= v < 16384 for v in (x, y)):
            raise ValueError("Invalid route cell")
        if (x, y) not in seen and index_of(origin, (x, y)) >= cursor:
            cells.append([x, y])
            seen.add((x, y))
    return dict(version=1, origin=list(origin), start=cursor, priority=cells)


def configure(db, plan, helper):
    origin = tuple(plan["origin"])
    start = plan["start"]
    if len(origin) != 2 or not all(type(v) is int and 0 <= v < 16384 for v in origin):
        raise ValueError("Invalid origin")
    if type(start) is not int or start < 0 or assignment(origin, start, plan["priority"]) != plan:
        raise ValueError("Invalid assignment")
    fingerprint = hashlib.sha256(json.dumps(plan, sort_keys=True).encode()).hexdigest()
    spiral.init(db, origin)
    with db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("CREATE TABLE IF NOT EXISTS pairing(id PRIMARY KEY CHECK(id=1), digest, helper, start)")
        db.execute("""CREATE TABLE IF NOT EXISTS reserved(
                    seq INTEGER PRIMARY KEY, x INTEGER, y INTEGER, UNIQUE(x,y))""")
        current = db.execute("SELECT digest,helper FROM pairing").fetchone()
        if current:
            if tuple(current) != (fingerprint, int(helper)):
                raise ValueError("Already paired with another plan or role")
            return fingerprint
        cursor, total = db.execute("SELECT cursor,total FROM progress").fetchone()
        if (helper and (total or cursor)) or (not helper and cursor != start):
            raise ValueError("Spiral has advanced or helper is not empty")
        db.execute("INSERT INTO pairing VALUES(1,?,?,?)", (fingerprint, int(helper), start))
        db.executemany("INSERT INTO reserved VALUES(?,?,?)",
                       ((i, x, y) for i, (x, y) in enumerate(plan["priority"])))
        db.execute("UPDATE progress SET cursor=?", (start,))
    return fingerprint


def next_job(db, origin, cursor):
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='pairing'").fetchone():
        return spiral.next_cell(origin, cursor)
    helper, start = db.execute("SELECT helper,start FROM pairing WHERE id=1").fetchone()
    solo = db.execute("SELECT 1 FROM sqlite_master WHERE name='solo'").fetchone()
    if helper or solo:
        pending = db.execute("SELECT x,y FROM reserved ORDER BY seq LIMIT 1").fetchone()
        if pending:
            # Priority jobs must never move the spiral cursor.
            return None, *pending
    while cell := spiral.next_cell(origin, max(start, cursor)):
        index, x, y = cell
        # The host gets two thirds of ordinary cells. Only the helper
        # may visit reserved routes, even if the machines never reconnect.
        if solo:
            if not db.execute("SELECT 1 FROM results WHERE x=? AND y=?", (x, y)).fetchone():
                return cell
        elif (index - start) % 3 == 2:
            if helper and not db.execute("SELECT 1 FROM results WHERE x=? AND y=?", (x, y)).fetchone():
                return cell
        elif not helper and not db.execute("SELECT 1 FROM reserved WHERE x=? AND y=?", (x, y)).fetchone():
            return cell
        cursor = index + 1
    return None


def pair_host(priority, output):
    if not spiral.PAUSE.exists():
        raise ValueError("Pause and stop the existing worker first")
    with spiral.worker_lock(), closing(sqlite3.connect(spiral.DB)) as db:
        x, y, cursor = db.execute("SELECT ox,oy,cursor FROM progress").fetchone()
        plan = assignment((x, y), cursor, json.loads(priority.read_bytes()))
        digest = configure(db, plan, False)
        output.write_text(json.dumps(plan), encoding="utf8")
        print("Host paired", digest[:12], "route cells", len(plan["priority"]))


if __name__ == "__main__":
    pair_host(Path("priority.json"), Path("plan.json"))
