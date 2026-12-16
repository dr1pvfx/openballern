"""Private, opt-in, append-only scenery delivery for a trusted Atlas builder."""

from contextlib import closing
import hashlib
import http.client
import json
import re
import sqlite3
import threading
import time
from urllib.parse import urlsplit

from . import dispatch, ride, spiral


def setup(db, origin):
    # One transaction seeds old results and subscribes to future commits.
    with db:
        db.execute("BEGIN IMMEDIATE")
        db.execute("CREATE TABLE IF NOT EXISTS destination(origin TEXT PRIMARY KEY)")
        current = db.execute("SELECT origin FROM destination").fetchone()
        if current:
            if current[0] != origin:
                raise ValueError("Unexpected Atlas destination change")
            return
        db.execute("INSERT INTO destination VALUES(?)", (origin,))
        db.execute("""CREATE TABLE outbox(x INTEGER, y INTEGER, fresh INTEGER DEFAULT 1,
                    due INTEGER DEFAULT 0, attempts INTEGER DEFAULT 0, error TEXT, PRIMARY KEY(x,y))""")
        db.execute("CREATE INDEX delivery ON outbox(due, fresh DESC)")
        db.execute("INSERT INTO outbox(x,y,fresh) SELECT x,y,0 FROM results")
        db.execute("""CREATE TRIGGER enqueue AFTER INSERT ON results BEGIN
                   INSERT INTO outbox(x,y) VALUES(new.x,new.y); END""")


class Publisher:
    def __init__(self, config):
        url = urlsplit(config["origin"])
        self.token = config["token"]
        if (url.scheme != "https" or not url.hostname or url.username is not None
                or url.path or url.query or url.fragment or not re.fullmatch("[a-f0-9]{64}", self.token)):
            raise ValueError("Expected HTTPS origin and dedicated writer token")
        self.conn = http.client.HTTPSConnection(url.hostname, url.port, timeout=30)

    def jobs(self):
        self.conn.request("GET", "/v1/atlas-jobs", headers={"Authorization": "Bearer " + self.token})
        response = self.conn.getresponse()
        data = response.read(32769)
        if response.status != 200 or len(data) > 32768:
            raise RuntimeError(f"Queue HTTP {response.status}")
        return json.loads(data)

    def report(self, snapshot):
        self.conn.request("POST", "/v1/atlas-status", json.dumps(snapshot), {
            "Authorization": "Bearer " + self.token, "Content-Type": "application/json",
        })
        response = self.conn.getresponse()
        response.read(4096)
        if response.status != 204:
            raise RuntimeError(f"Status HTTP {response.status}")

    def send(self, x, y, tile):
        checksum = hashlib.sha256(tile).hexdigest()
        self.conn.request("POST", "/v1/atlas-sync", tile, {
            "Authorization": "Bearer " + self.token, "Content-Type": "application/octet-stream",
            "X-Atlas-SHA256": checksum,
        })
        response = self.conn.getresponse()
        data = response.read(4096)
        if response.status not in (200, 201):
            raise RuntimeError(f"HTTP {response.status}")
        receipt = json.loads(data)
        if receipt != dict(cell=[x, y], sha256=checksum):
            raise ValueError("Unexpected receipt")


def deliver(db, publisher, credit):
    row = db.execute("""SELECT x,y,attempts FROM outbox WHERE due<=?
                      ORDER BY due,fresh DESC LIMIT 1""", (int(time.time()),)).fetchone()
    if not row:
        return None
    x, y, attempts = row
    try:
        raw = db.execute("SELECT data FROM results WHERE x=? AND y=?", (x, y)).fetchone()[0]
        publisher.send(x, y, ride.pack(x, y, raw, credit))
    except Exception as exc:
        # Keep malformed tiles for diagnosis and let other tiles pass them.
        message = str(exc) if re.fullmatch(r"HTTP [0-9]{3}", str(exc)) else type(exc).__name__
        with db:
            db.execute("UPDATE outbox SET due=?,attempts=attempts+1,error=? WHERE x=? AND y=?",
                       (int(time.time()) + min(3600, 60 * 2**min(attempts, 6)), message, x, y))
        return False
    with db:
        db.execute("DELETE FROM outbox WHERE x=? AND y=?", (x, y))
    return True


class Activity:
    """One replaceable snapshot. Never delay tile delivery or replay old work."""

    def __init__(self):
        self.snapshot = {}
        self.changed = threading.Event()

    def update(self, batch=(), queued=(), requested=False):
        # Local reservations can be private. Only indexed spiral jobs are
        # public. The server checks its own requests against public classics.
        snapshot = {}
        if requested and batch:
            snapshot["requested"] = [(x, y) for _, x, y in batch]
        elif not requested:
            for name, rows in (("active", batch), ("queued", queued)):
                cells = [(x, y) for index, x, y in rows if index is not None]
                if cells:
                    snapshot[name] = cells
        if self.snapshot != snapshot:
            self.snapshot = snapshot
            self.changed.set()

    def publish(self, config):
        writer = Publisher(config)
        writer.conn.timeout = 6
        while True:
            self.changed.clear()
            snapshot = self.snapshot
            try:
                writer.report(snapshot)
            except (OSError, http.client.HTTPException, RuntimeError):
                writer.conn.close()
                time.sleep(10)
                continue
            self.changed.wait(6 if snapshot else None)


def run(config):
    credit = " ".join((spiral.SOURCE / "ride-credits.txt").read_text(encoding="utf-8-sig").split())
    with closing(sqlite3.connect(spiral.DB, timeout=30)) as db:
        publisher = Publisher(config)
        failures = 0
        solo = db.execute("SELECT 1 FROM sqlite_master WHERE name='solo'").fetchone()
        poll = 0
        while True:
            if spiral.PAUSE.exists():
                time.sleep(2)
                continue
            if solo and time.monotonic() >= poll:
                try:
                    dispatch.refresh(db, publisher.jobs())
                    poll = time.monotonic() + 30
                except (OSError, http.client.HTTPException, RuntimeError, ValueError, sqlite3.Error):
                    # An unavailable queue must never stop tile delivery.
                    publisher.conn.close()
                    poll = time.monotonic() + 120
            try:
                result = deliver(db, publisher, credit)
            except sqlite3.Error:
                result = False
            if result is False:
                publisher.conn.close()
                failures = min(failures + 1, 8)
                time.sleep(2**failures)
            else:
                failures = 0
                time.sleep(0.02 if result else 1)


def start(db):
    path = spiral.ROOT / "writer.json"
    if path.exists():
        config = json.loads(path.read_bytes())
        Publisher(config).conn.close()
        if not (spiral.SOURCE / "ride-credits.txt").is_file():
            raise ValueError("Missing survey credits")
        setup(db, config["origin"])
        dispatch.setup(db)
        threading.Thread(target=run, args=(config,), daemon=True).start()
        if db.execute("SELECT 1 FROM sqlite_master WHERE name='solo'").fetchone():
            activity = Activity()
            threading.Thread(target=activity.publish, args=(config,), daemon=True).start()
            return activity
