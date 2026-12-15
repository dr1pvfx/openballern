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
import zlib

from . import build, planet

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


def save(db, cell, raw, classified):
    index, x, y = cell
    with db:
        db.execute("INSERT INTO results VALUES(?,?,?)", (x, y, raw))
        if index is None:
            if not db.execute("DELETE FROM reserved WHERE x=? AND y=?", (x, y)).rowcount:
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
            pipe.send((zlib.compress(build.encode(result), 4), used, ""))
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


def supervise(db, origin):
    from .pair import next_job

    if db.execute("SELECT 1 FROM sqlite_master WHERE name='pairing'").fetchone():
        if db.execute("SELECT helper FROM pairing").fetchone()[0]:
            raise ValueError("Use the Mac worker on this database")

    process = pipe = None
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
        nonlocal process, pipe
        if process:
            process.terminate()
            process.join()
            process.close()
            pipe.close()
            process = pipe = None

    try:
        while True:
            cursor = db.execute("SELECT cursor FROM progress").fetchone()[0]
            cell = next_job(db, origin, cursor)
            if PAUSE.exists() or shutil.disk_usage(ROOT).free < RESERVE or not cell:
                reason = "Paused for gaming" if PAUSE.exists() else "Low disk space" if cell else "Complete"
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
            if not process:
                pipe, remote = mp.Pipe()
                process = mp.Process(target=child, args=(remote,), daemon=True)
                process.start()
                remote.close()
            _, x, y = cell
            started = time.monotonic()
            message = f"Mapping {x} / {y}"
            report(message)
            try:
                pipe.send((x, y))
                while not PAUSE.exists():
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
                    continue
                raw, used, error = packet
                if error:
                    raise RuntimeError(error)
                save(db, cell, raw, used)
            except (RuntimeError, OSError, EOFError, sqlite3.Error) as exc:
                stop()
                failures += 1
                delay = min(900, 15 * 2 ** min(failures, 6))
                report(f"Retry in {delay}s / {str(exc)[:180]}")
                due = time.monotonic() + delay
                continue
            failures = 0
            report(f"Saved {x} / {y}   ·   Cooling down")
            due = time.monotonic() + DELAY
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
            supervise(db, origin)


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
