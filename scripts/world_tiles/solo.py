"""Reunite two stopped Atlas workers without losing the skipped spiral indices."""

from contextlib import closing
import json
import os
from pathlib import Path
import sqlite3
import sys
import time

from . import pair, queue, spiral


def migrate(host, helper, priority):
    """Call under the host worker lock with a closed backup of the retired helper."""
    if host.execute("SELECT 1 FROM sqlite_master WHERE name='solo'").fetchone():
        raise ValueError("Already reunited")
    digest, role, start = host.execute("SELECT digest,helper,start FROM pairing").fetchone()
    if role or helper.execute("SELECT digest,helper,start FROM pairing").fetchone() != (digest, 1, start):
        raise ValueError("Expected the matching helper")
    origin = host.execute("SELECT ox,oy FROM progress").fetchone()
    if helper.execute("SELECT ox,oy FROM progress").fetchone() != origin:
        raise ValueError("Different origins")
    total, classified = helper.execute("SELECT total,classified FROM progress").fetchone()
    if helper.execute("SELECT count(*) FROM results").fetchone()[0] != total:
        raise ValueError("Incomplete helper database")
    if host.execute("SELECT total FROM progress").fetchone() != host.execute("SELECT count(*) FROM results").fetchone():
        raise ValueError("Incomplete host database")
    with host:
        host.execute("BEGIN IMMEDIATE")
        for x, y, raw in helper.execute("SELECT x,y,data FROM results"):
            queue.valid_result(raw, x, y)
            host.execute("INSERT INTO results VALUES(?,?,?)", (x, y, raw))
        host.execute("DELETE FROM reserved WHERE EXISTS (SELECT 1 FROM results r WHERE r.x=reserved.x AND r.y=reserved.y)")
        if set(host.execute("SELECT x,y FROM reserved")) != set(helper.execute("SELECT x,y FROM reserved")):
            raise ValueError("Mismatched remaining routes")
        # Leave the old pairing fingerprint in place as a guard against re-pairing.
        # Replay from the split, skipping any results already held by either worker.
        host.execute("CREATE TABLE solo(start INTEGER NOT NULL)")
        host.execute("INSERT INTO solo VALUES(?)", (start,))
        host.execute("UPDATE progress SET total=total+?,classified=classified+?,cursor=?,state='Reunited'",
                     (total, classified, start))
        if not isinstance(priority, list) or len(priority) > 50000:
            raise ValueError("Invalid priority list")
        for i, (x, y) in enumerate(priority):
            if not all(type(v) is int and 0 <= v < 16384 for v in (x, y)):
                raise ValueError("Invalid priority tile")
            host.execute("""INSERT OR IGNORE INTO reserved(seq,x,y)
                            SELECT ?,?,? WHERE NOT EXISTS (SELECT 1 FROM results WHERE x=? AND y=?)""",
                         (i - len(priority), x, y, x, y))
    return total


def batch_for(db, origin, first):
    if first[0] is None:
        return [(None, x, y) for x, y in db.execute("SELECT x,y FROM reserved ORDER BY seq LIMIT 2")]
    second = pair.next_job(db, origin, first[0] + 1)
    return [first, second] if second else [first]


def active(seconds=90):
    """Avoid GPU work while the interactive Windows session is in use."""
    if os.name != "nt":
        return False
    import ctypes
    from ctypes import wintypes

    class LastInput(ctypes.Structure):
        _fields_ = [("size", wintypes.UINT), ("tick", wintypes.DWORD)]

    info = LastInput(ctypes.sizeof(LastInput), 0)
    if not ctypes.windll.user32.GetLastInputInfo(ctypes.byref(info)):
        return True
    return ((ctypes.windll.kernel32.GetTickCount() - info.tick) & 0xFFFFFFFF) < seconds * 1000


def main(snapshot, extra):
    if not spiral.PAUSE.exists():
        raise ValueError("Pause and stop both workers first")
    with spiral.worker_lock(), closing(sqlite3.connect(spiral.DB.as_uri() + "?mode=rw", uri=True)) as db:
        backup = spiral.ROOT / ("before-solo-" + str(time.time_ns()) + ".db")
        with closing(sqlite3.connect(backup)) as target:
            db.backup(target)
            if target.execute("PRAGMA quick_check").fetchone() != ("ok",):
                raise ValueError("Backup failed verification")
        with closing(sqlite3.connect(snapshot.resolve().as_uri() + "?mode=ro", uri=True)) as helper:
            print("Imported", migrate(db, helper, json.loads(extra.read_bytes())), "tiles")
            print("Priority tiles remaining", db.execute("SELECT count(*) FROM reserved").fetchone()[0])


if __name__ == "__main__":
    main(*map(Path, sys.argv[1:]))
