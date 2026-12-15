"""One solo supervisor, one replaceable window of server-requested tiles."""

import time


def setup(db):
    with db:
        db.execute("""CREATE TABLE IF NOT EXISTS atlas_jobs(
            x INTEGER, y INTEGER, rank INTEGER, due INTEGER DEFAULT 0, PRIMARY KEY(x,y))""")


def refresh(db, rows):
    if not isinstance(rows, list) or len(rows) > 512 or any(
        not isinstance(row, list) or len(row) != 2 or
        any(type(n) is not int or not 0 <= n < 16384 for n in row) for row in rows
    ):
        raise ValueError("Invalid Atlas queue")
    # Keep the previous window on any failure. A new snapshot drops cancelled
    # requests but must not reset a failed tile's retry time.
    with db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("UPDATE atlas_jobs SET rank=-1")
        db.executemany("""INSERT INTO atlas_jobs(x,y,rank) VALUES(?,?,?)
            ON CONFLICT(x,y) DO UPDATE SET rank=excluded.rank""",
                       ((x, y, i) for i, (x, y) in enumerate(rows)))
        db.execute("DELETE FROM atlas_jobs WHERE rank=-1")


def batch(db):
    return [(None, x, y) for x, y in db.execute("""
        SELECT j.x,j.y FROM atlas_jobs j WHERE due<=? AND NOT EXISTS
        (SELECT 1 FROM results r WHERE r.x=j.x AND r.y=j.y) ORDER BY rank LIMIT 2""",
                                                (int(time.time()),))]


def retry(db, cell):
    with db:
        db.execute("UPDATE atlas_jobs SET due=? WHERE x=? AND y=?",
                   (int(time.time()) + 900, *cell[1:]))
