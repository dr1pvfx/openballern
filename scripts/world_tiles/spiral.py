"""One local expedition. Run from a private installation with -m scripts.world_tiles.spiral."""

from contextlib import closing, contextmanager
import ipaddress
import json
import math
import multiprocessing as mp
import os
from pathlib import Path
import shutil
import socket
import sqlite3
import sys
import time

from . import build, geometry, planet

MODEL = "qwen4:35b-a3b"
ROOT = Path(__file__).resolve().parents[2]
DB = ROOT / "atlas.db"
PAUSE = ROOT / "paused"
SOURCE = ROOT / "source"
RESERVE = 80 << 30
DELAY = 20


def next_cell(origin, index, size=16384):
    """Clockwise rings starting east. Wrap longitude once, clip at Mercator limits."""
    x, y = origin
    if index == 0:
        return 0, x, y
    limit = max(size // 2, y, size - 1 - y)
    while index < (2 * limit + 1) ** 2:
        r = (math.isqrt(index) + 1) // 2
        side, step = divmod(index - (2 * r - 1) ** 2, 2 * r)
        dx, dy = ((r, 1 - r + step), (r - 1 - step, r), (-r, r - 1 - step), (1 - r + step, -r))[side]
        if -(size // 2) <= dx < (size + 1) // 2 and 0 <= y + dy < size:
            return index, (x + dx) % size, y + dy
        # Skip entire edges beyond the poles or wrapped longitude.
        outside = (
            side % 2 == 0
            and not -(size // 2) <= dx < (size + 1) // 2
            or side % 2 == 1
            and not 0 <= y + dy < size
        )
        index += 2 * r - step if outside else 1
    return None


def init(db, origin):
    db.executescript("""
      PRAGMA journal_mode=WAL;
      CREATE TABLE IF NOT EXISTS progress(
        id INTEGER PRIMARY KEY CHECK(id=1), ox, oy, cursor, total, classified, x, y, state, heartbeat);
      CREATE TABLE IF NOT EXISTS results(x INTEGER,y INTEGER,data BLOB,PRIMARY KEY(x,y)) WITHOUT ROWID;
    """)
    with db:
        db.execute("INSERT OR IGNORE INTO progress VALUES(1,?,?,0,0,0,NULL,NULL,'Starting',0)", origin)
        if db.execute("SELECT ox,oy FROM progress").fetchone() != origin:
            raise ValueError("This database belongs to another origin")


def save(db, cell, raw, classified, requested=False):
    index, x, y = cell
    with db:
        db.execute("INSERT INTO results VALUES(?,?,?)", (x, y, raw))
        if index is None:
            if not db.execute("DELETE FROM reserved WHERE x=? AND y=?", (x, y)).rowcount and not requested:
                raise ValueError("Unexpected route cell")
        db.execute(
            "UPDATE progress SET cursor=coalesce(?,cursor),total=total+1,classified=classified+?,x=?,y=?",
            (None if index is None else index + 1, int(classified), x, y),
        )


def status(db):
    db.row_factory = sqlite3.Row
    return dict(db.execute("SELECT * FROM progress").fetchone())


def local_ip():
    config = SOURCE / "ollama-ip.txt"
    if not config.exists():
        return "127.0.0.1"
    host = ipaddress.IPv4Address(config.read_text(encoding="utf-8-sig").strip())
    if host.is_unspecified or host.is_multicast:
        raise ValueError("Expected a single local IPv4 address")
    with socket.socket() as test:
        test.bind((str(host), 0))
    return str(host)


def local_client():
    import requests

    client = requests.Session()
    client.trust_env = False
    return client


def ensure_model(pipe):
    requests = local_client()

    url = f"http://{local_ip()}:11434/api/"
    response = requests.get(url + "tags", timeout=10)
    response.raise_for_status()
    if any(item["name"] == MODEL for item in response.json()["models"]):
        return
    if shutil.disk_usage(ROOT).free < RESERVE + (40 << 30):
        raise RuntimeError("Not enough space for Qwen4 and disk reserve")
    with requests.post(url + "pull", json={"model": MODEL}, stream=True, timeout=300) as response:
        response.raise_for_status()
        last = 0
        for line in response.iter_lines():
            if not line:
                continue
            event = json.loads(line)
            if "error" in event:
                raise RuntimeError(event["error"])
            if event["status"] == "success":
                return
            if time.monotonic() - last >= 5:
                last = time.monotonic()
                text = event["status"]
                if event.get("total"):
                    text = f"{event.get('completed',0)/1e9:.2f} / {event['total']/1e9:.2f} GB"
                pipe.send("Preparing Qwen4   ·   " + text)
    raise RuntimeError("Model download interrupted")


def child(pipe):
    # No database writes from the disposable worker. A pause can cancel any download or inference.
    for key in ("OPENBLAS_NUM_THREADS", "OMP_NUM_THREADS", "MKL_NUM_THREADS"):
        os.environ[key] = "1"
    ready = False
    while True:
        try:
            x, y = pipe.recv()
        except EOFError:
            return
        try:
            if not ready:
                ensure_model(pipe)
                ready = True
                pipe.send(f"Mapping {x} / {y}")
            result = planet.scene(SOURCE, x, y, MODEL, local_ip())
            used = bool(result["details"].get("look"))
            if used:
                result["details"]["model"] = MODEL
            pipe.send((geometry.compress(build.encode(result)), used, ""))
        except Exception as exc:
            pipe.send((None, False, f"{type(exc).__name__} {exc}"[:240]))


def unload():
    requests = local_client()

    url = f"http://{local_ip()}:11434/api/"

    def loaded():
        r = requests.get(url + "ps", timeout=4)
        r.raise_for_status()
        return any(m["name"] == MODEL for m in r.json()["models"])

    if loaded():
        requests.post(
            url + "generate", json={"model": MODEL, "keep_alive": 0, "stream": False}, timeout=30
        ).raise_for_status()
    for _ in range(10):
        if not loaded():
            return
        time.sleep(1)
    raise RuntimeError("Model still resident")


def upcoming(db, origin, batch):
    """The next two ordinary batches, subject to higher-priority requests."""
    from .pair import next_job

    jobs = []
    cursor = batch[-1][0]
    while cursor is not None and len(jobs) < 4:
        cell = next_job(db, origin, cursor + 1)
        if not cell or cell[0] is None:
            break
        jobs.append(cell)
        cursor = cell[0]
    return jobs


def supervise(db, origin, activity=None):
    from . import dispatch
    from .pair import next_job

    if db.execute("SELECT 1 FROM sqlite_master WHERE name='pairing'").fetchone():
        if db.execute("SELECT helper FROM pairing").fetchone()[0]:
            raise ValueError("Use the Mac worker on this database")

    solo = db.execute("SELECT 1 FROM sqlite_master WHERE name='solo'").fetchone()
    if solo:
        from .solo import active
    else:
        def active():
            return False

    remote_queue = solo and (ROOT / "writer.json").exists()
    workers = []
    failures = 0
    due = 0
    previous = ""
    last = 0

    def report(message):
        nonlocal previous, last
        if previous != message or time.monotonic() - last >= 10:
            with db:
                db.execute("UPDATE progress SET state=?, heartbeat=?", (message, time.time()))
            previous, last = message, time.monotonic()

    def stop():
        if activity:
            activity.update()
        while workers:
            process, pipe = workers.pop()
            process.terminate()
            process.join()
            process.close()
            pipe.close()

    try:
        while True:
            cursor = db.execute("SELECT cursor FROM progress").fetchone()[0]
            requested = dispatch.batch(db) if remote_queue else []
            cell = requested[0] if requested else next_job(db, origin, cursor)
            reason = None
            if PAUSE.exists():
                reason = "Paused for gaming"
            elif active():
                reason = "Waiting for 90s idle"
            elif shutil.disk_usage(ROOT).free < RESERVE:
                reason = "Low disk space"
            elif not cell:
                reason = "Complete"
            if reason:
                stop()
                if previous != reason:
                    report("Releasing Qwen memory")
                    try:
                        unload()
                    except Exception:
                        report(reason + " / GPU release unconfirmed")
                        time.sleep(5)
                        continue
                report(reason)
                due = 0
                failures = 0
                time.sleep(1)
                continue
            if time.monotonic() < due:
                report(previous)
                time.sleep(0.5)
                continue
            batch = requested or [cell]
            if solo and not requested:
                from .solo import batch_for
                batch = batch_for(db, origin, cell)
            try:
                while len(workers) < len(batch):
                    pipe, remote = mp.Pipe()
                    process = mp.Process(target=child, args=(remote,), daemon=True)
                    process.start()
                    remote.close()
                    workers.append((process, pipe))
                for (_, pipe), (_, x, y) in zip(workers, batch):
                    pipe.send((x, y))
                if activity:
                    queued = upcoming(db, origin, batch)
                    activity.update(batch, queued, bool(requested))
                # Only this supervisor commits. Keep cursor order even when the
                # second lane returns first or a pause discards in-flight work.
                for lane, ((_, pipe), cell) in enumerate(zip(workers, batch)):
                    _, x, y = cell
                    started = time.monotonic()
                    message = f"Mapping {x} / {y}"
                    report(message)
                    while not PAUSE.exists() and not active():
                        if pipe.poll(0.4):
                            packet = pipe.recv()
                            if not isinstance(packet, str):
                                break
                            message = packet
                            started = time.monotonic()
                        if time.monotonic() - started > 600:
                            raise TimeoutError("Tile exceeded ten minutes")
                        report(message)
                    else:
                        stop()
                        break
                    raw, used, error = packet
                    if error:
                        raise RuntimeError(error)
                    save(db, cell, raw, used, requested=bool(requested))
                    if activity:
                        activity.update(batch[lane + 1:], queued, bool(requested))
                    failures = 0
                if not workers:
                    continue
            except (RuntimeError, OSError, EOFError, sqlite3.Error) as exc:
                stop()
                if requested:
                    dispatch.retry(db, cell)
                elif solo and cell[0] is None:
                    with db:
                        db.execute("UPDATE reserved SET seq=(SELECT max(seq)+1 FROM reserved) WHERE x=? AND y=?",
                                   cell[1:])
                failures += 1
                delay = min(900, 15 * 2 ** min(failures, 6))
                report(f"Retry in {delay}s / {str(exc)[:180]}")
                due = time.monotonic() + delay
                continue
            failures = 0
            report(f"Saved {x} / {y}   ·   Cooling down")
            due = time.monotonic() + (2 if solo else DELAY)
    finally:
        stop()


@contextmanager
def worker_lock():
    # A process-owned byte lock survives stale files and is released on exit.
    with (ROOT / "atlas.lock").open("a+b") as lock:
        try:
            if os.name == "nt":
                import msvcrt

                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
            else:
                import fcntl

                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError as exc:
            raise BlockingIOError("Atlas worker already running") from exc
        yield


def run():
    with worker_lock():
        focus = json.loads((SOURCE / "focus.json").read_bytes())
        origin = tuple(map(math.floor, focus))
        if len(origin) != 2 or not all(0 <= v < 16384 for v in origin):
            raise ValueError("Expected fractional zoom 14 tile coordinates")
        with closing(sqlite3.connect(DB, timeout=30)) as db:
            init(db, origin)
            activity = None
            if (ROOT / "writer.json").exists():
                from . import sync
                activity = sync.start(db)
            supervise(db, origin, activity)


def control(action):
    if action == "pause":
        PAUSE.touch()
    elif action == "resume":
        PAUSE.unlink(missing_ok=True)
    elif action == "run":
        try:
            run()
        except BlockingIOError:
            return
    elif action == "panel":
        from .panel import panel

        panel()
    elif action == "status":
        with closing(sqlite3.connect(DB)) as db:
            print(json.dumps(status(db)))
    else:
        raise ValueError("Expected run, status, panel, pause or resume")


if __name__ == "__main__":
    mp.freeze_support()
    control(sys.argv[1])
