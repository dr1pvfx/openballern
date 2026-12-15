"""One local SQLite owner, trusted workers over loopback or SSH port forwarding."""

from contextlib import closing
import http.client
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import itertools
import json
import re
import secrets
import sqlite3
import time
import zlib

from . import geometry
from .build import build, encode

LEASE = 360
MAX_BODY = 16 << 20
ATTEMPTS = 3


def database(path):
    return sqlite3.connect(path.resolve().as_uri() + "?mode=rw", timeout=30, uri=True)


def seed(path, snapshot, keys):
    with closing(sqlite3.connect(path, timeout=30)) as db:
        if db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='progress'").fetchone():
            raise ValueError("Use a separate coordinator database for enhancements, never a spiral")
        db.executescript("""
          PRAGMA journal_mode=WAL;
          CREATE TABLE IF NOT EXISTS dataset(id INTEGER PRIMARY KEY CHECK(id=1), snapshot TEXT);
          CREATE TABLE IF NOT EXISTS jobs(
            x INTEGER, y INTEGER, state TEXT DEFAULT 'ready', due INTEGER DEFAULT 0,
            attempts INTEGER DEFAULT 0, worker TEXT, lease TEXT, error TEXT,
            PRIMARY KEY(x,y), CHECK(x BETWEEN 0 AND 16383 AND y BETWEEN 0 AND 16383)
          ) WITHOUT ROWID;
          CREATE INDEX IF NOT EXISTS schedule ON jobs(state,due);
          CREATE TABLE IF NOT EXISTS results(x INTEGER,y INTEGER,data BLOB,PRIMARY KEY(x,y)) WITHOUT ROWID;
        """)
        with db:
            db.execute("INSERT OR IGNORE INTO dataset VALUES (1,?)", (snapshot,))
            check_snapshot(db, snapshot)
        before = db.total_changes
        keys = iter(keys)
        while batch := list(itertools.islice(keys, 2048)):
            if not all(type(n) is int and 0 <= n < 16384 for key in batch for n in key):
                raise ValueError("Invalid tile")
            with db:
                db.executemany("INSERT OR IGNORE INTO jobs(x,y) VALUES(?,?)", batch)
        return db.total_changes - before


def demand_list(source):
    if source.stat().st_size > 8 << 20:
        raise ValueError("Oversize enhancement list")
    items = json.loads(source.read_bytes())
    if not isinstance(items, list):
        raise ValueError("Expected a ranked list")
    rows = {}
    for item in items:
        if not isinstance(item, dict) or set(item) != {"x", "y", "visits", "pending"}:
            raise ValueError("Invalid enhancement")
        x, y, visits, pending = (item[k] for k in ("x", "y", "visits", "pending"))
        if (any(type(n) is not int for n in (x, y, visits, pending)) or
                not 0 <= x < 16384 or not 0 <= y < 16384 or not 0 < pending <= visits < 2**63):
            raise ValueError("Invalid enhancement")
        if (x, y) not in rows or rows[x, y]["pending"] < pending:
            rows[x, y] = item
    return sorted(rows.values(), key=lambda row: (-row["pending"], row["x"], row["y"]))


def seed_demand(path, snapshot, source):
    """Prioritize real visits over normal ready work in a separate enhancement pass."""
    items = demand_list(source)
    seed(path, snapshot, [])
    with closing(database(path)) as db, db:
        # Nonpositive due values are immediately eligible. The existing
        # (state,due) index orders higher counts first, even on old databases.
        # Leave active leases, completed cells and retry delays untouched.
        db.executemany("""INSERT INTO jobs(x,y,due) VALUES(?,?,?)
            ON CONFLICT(x,y) DO UPDATE SET due=excluded.due
            WHERE jobs.state='ready' AND jobs.due<=0 AND jobs.due!=excluded.due""",
            ((row["x"], row["y"], -row["pending"]) for row in items))
        return db.total_changes


def check_snapshot(db, name):
    if db.execute("SELECT snapshot FROM dataset").fetchone() != (name,):
        raise ValueError("Snapshot mismatch")


def valid_result(data, x, y):
    return decode_result(data, x, y)["tile"]


def decode_result(data, x, y):
    """Validate the shareable base. Private details are decoded by each renderer."""
    result = json.loads(geometry.scene(data))
    tile = result["tile"]
    credit = tile["credit"]
    if (
        set(result) != {"tile", "details"}
        or not isinstance(result["details"], dict)
        or set(tile) != {"version", "style", "x", "y", "heights", "credit", "objects"}
        or (tile["x"], tile["y"], tile["style"], tile["version"]) != (x, y, "game", 1)
        or not 1 <= len(credit.encode()) <= 240
        or credit.strip() != credit
        or not credit.isprintable()
        or len(tile["heights"]) != 4225
        or not all(-600 <= h <= 9200 for h in tile["heights"])
        or len(tile["objects"]) > 4000
        or len(encode(tile)) > 2 << 20
    ):
        raise ValueError("Invalid game tile")
    remaining = 32000
    for obj in tile["objects"]:
        kind, points = obj["kind"], obj["points"]
        remaining -= len(points)
        minimum = {
            "tree": 1,
            "road": 2,
            "path": 2,
            "cycleway": 2,
            "river": 2,
            "water": 3,
            "forest": 3,
            "building": 3,
            "grass": 3,
            "farm": 3,
            "park": 3,
        }[kind]
        if (
            remaining < 0
            or not minimum <= len(points) <= (1 if minimum == 1 else 256)
            or any(not (0 <= a <= 1 and 0 <= b <= 1) for a, b in points)
            or any(a == b for a, b in zip(points, points[1:]))
        ):
            raise ValueError("Invalid path")
        if minimum == 3:
            area = sum(a * d - b * c for (a, b), (c, d) in zip(points, points[1:] + points[:1]))
            if points[0] == points[-1] or abs(area) <= 1e-14:
                raise ValueError("Invalid polygon")
        if kind == "building":
            if not set(obj).issubset({"height", "color", "kind", "points"}):
                raise ValueError("Unexpected fields")
            if not 1 <= obj["height"] <= 1000 or not re.fullmatch(
                "#[a-fA-F0-9]{6}", obj.get("color", "#000000")
            ):
                raise ValueError("Invalid building")
        elif set(obj) != {"kind", "points"}:
            raise ValueError("Unexpected fields")
    return result


def dispatch(path, op, msg, data=b""):
    """The coordinator clock owns all expiry decisions. Never hold a lock while building."""
    if op == "finish":
        if len(data) > MAX_BODY:
            raise ValueError("Oversize result")
        valid_result(data, msg["x"], msg["y"])
    with closing(database(path)) as db, db:
        db.execute("BEGIN IMMEDIATE")
        now = int(time.time())
        if op == "claim":
            check_snapshot(db, msg["snapshot"])
            if not re.fullmatch(r"[\w.-]{1,64}", msg["worker"]):
                raise ValueError("Invalid worker name")
            db.execute(
                """UPDATE jobs SET state=CASE WHEN attempts>=? THEN 'failed' ELSE 'ready' END,
                       lease=NULL,error='expired' WHERE state='leased' AND due<=?""",
                (ATTEMPTS, now),
            )
            row = db.execute(
                """SELECT x,y FROM jobs WHERE state='ready' AND due<=?
                              ORDER BY due,x,y LIMIT 1""",
                (now,),
            ).fetchone()
            if not row:
                pending = db.execute(
                    "SELECT 1 FROM jobs WHERE state IN ('ready','leased') LIMIT 1"
                ).fetchone()
                return {"wait": bool(pending)}
            token = secrets.token_hex(16)
            db.execute(
                """UPDATE jobs SET state='leased', attempts=attempts+1, due=?, worker=?, lease=?
                       WHERE x=? AND y=?""",
                (now + LEASE, msg["worker"], token, *row),
            )
            return dict(x=row[0], y=row[1], lease=token)
        key = msg["x"], msg["y"]
        match = (*key, msg["lease"], now)
        where = " WHERE x=? AND y=? AND state='leased' AND lease=? AND due>?"
        if op == "finish":
            updated = db.execute("UPDATE jobs SET state='done',error=NULL,lease=NULL,due=0" + where, match)
            if updated.rowcount:
                db.execute("INSERT INTO results VALUES(?,?,?)", (*key, data))
        elif op == "fail":
            updated = db.execute(
                """UPDATE jobs SET state=CASE WHEN attempts>=? THEN 'failed' ELSE 'ready' END,
                                 due=?+attempts*10, error=?,lease=NULL""" + where,
                (ATTEMPTS, now, msg["error"][:100], *match),
            )
        else:
            raise ValueError("Unknown operation")
        return {"accepted": bool(updated.rowcount)}


def server(path, token, port):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            self.connection.settimeout(45)
            if not secrets.compare_digest(self.headers.get("Authorization", ""), "Bearer " + token):
                self.send_error(403)
                return
            try:
                n = int(self.headers.get("Content-Length", "-1"))
                if not 0 <= n <= MAX_BODY:
                    raise ValueError("Bad length")
                msg = json.loads(self.headers["Job"])
                payload = self.rfile.read(n)
                if len(payload) != n:
                    raise ValueError("Short request")
                response = encode(dispatch(path, self.path[1:], msg, payload))
            except (ValueError, KeyError, TypeError, IndexError, AttributeError, zlib.error):
                self.send_error(400)
                return
            self.send_response(200)
            self.send_header("Content-Length", str(len(response)))
            self.end_headers()
            self.wfile.write(response)

    return ThreadingHTTPServer(("127.0.0.1", port), Handler)


def request(port, token, op, msg, data=b""):
    with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=60)) as conn:
        conn.request("POST", "/" + op, data, {"Authorization": "Bearer " + token, "Job": json.dumps(msg)})
        response = conn.getresponse()
        if response.status != 200:
            raise ValueError(f"Coordinator rejected {op} (HTTP {response.status})")
        return json.loads(response.read(4096))


def work(args, send):
    count = 0
    failed = 0
    while not args.limit or count < args.limit:
        try:
            job = send("claim", dict(worker=args.worker, snapshot=args.snapshot))
            if "wait" in job:
                if not args.watch and not job["wait"]:
                    break
                time.sleep(5 if job["wait"] else 30)
                continue
            start = time.monotonic()
            x, y = job["x"], job["y"]
            try:
                data = geometry.compress(encode(build(args, x, y)))
                if len(data) > MAX_BODY:
                    raise ValueError("Tile exceeds transfer limit")
                valid_result(data, x, y)
            except Exception as error:
                # The local terminal gets diagnostic detail. Keep paths out of shared state.
                failed += 1
                print(x, y, "failed", error, flush=True)
                send("fail", dict(job, error=type(error).__name__))
                # A missing mount or offline model must not consume the entire planet queue.
                if failed >= 3:
                    if not args.watch:
                        raise RuntimeError("Three consecutive failures. Check inputs and retry.")
                    time.sleep(120)
                    failed = 0
            else:
                failed = 0
                result = send("finish", job, data)
                print(
                    x,
                    y,
                    "saved" if result["accepted"] else "expired",
                    len(data),
                    "bytes",
                    round(time.monotonic() - start, 2),
                    "seconds",
                    flush=True,
                )
            count += 1
            if args.delay:
                time.sleep(args.delay)
        except (OSError, http.client.HTTPException):
            if not args.watch:
                raise
            print("Coordinator unavailable. Retrying in 30 seconds.", flush=True)
            time.sleep(30)
