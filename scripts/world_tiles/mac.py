"""One power-aware, local Qwen4 Atlas job per invocation. Run via scripts/heavy."""

import base64
from contextlib import closing
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
import zlib

from . import build, pair, planet, ride, spiral

MODEL = "Qwen4-35B-A3B-UD-IQ2_XXS"
GAME = Path.home() / "Library/Application Support/OpenZwift/Atlas"


def blocked():
    if spiral.PAUSE.exists():
        return "Paused"
    if shutil.disk_usage(spiral.ROOT).free < spiral.RESERVE:
        return "Low disk space"
    if "AC Power" not in subprocess.check_output(["/usr/bin/pmset", "-g", "batt"], text=True).splitlines()[0]:
        return "Waiting for AC power"
    return None


def classify(jpeg):
    folder = spiral.ROOT / "models"
    prompt, schema = build.vision_task()
    with tempfile.TemporaryDirectory(dir=spiral.ROOT) as temp:
        image = Path(temp) / "aerial.jpg"
        image.write_bytes(base64.b64decode(jpeg, validate=True))
        args = [
            "llama-cli", "-m", folder / "UD-IQ2_XXS" / f"{MODEL}-00001-of-00002.gguf",
            "--mmproj", folder / "mmproj-F16.gguf", "--lazy-mode", "on", "--cpu-moe",
            "--no-warmup", "--offline", "--reasoning", "off", "--single-turn", "--simple-io",
            "--no-show-timings", "--no-display-prompt", "--color", "off", "-t", "2",
            "-c", "2048", "-n", "120", "--temp", "0", "--image", image, "-p", prompt,
            "-j", json.dumps(schema),
        ]
        # A foreground, single-turn process releases the model between jobs.
        with subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              stdin=subprocess.DEVNULL, text=True) as proc:
            deadline = time.monotonic() + 240
            try:
                while True:
                    try:
                        output, _ = proc.communicate(timeout=2)
                        break
                    except subprocess.TimeoutExpired:
                        if blocked() or time.monotonic() >= deadline:
                            raise TimeoutError("Inference cancelled or timed out")
            finally:
                if proc.poll() is None:
                    proc.kill()
    if proc.returncode:
        raise RuntimeError(f"Local Qwen exited with status {proc.returncode}")
    result = json.loads(output[output.rindex("{"):output.rindex("}") + 1])
    if set(result) != set(build.QUADS) or any(v not in build.LOOKS for v in result.values()):
        raise ValueError("Invalid material classes")
    return [result[k] for k in build.QUADS]


def report(db, message):
    with db:
        db.execute("UPDATE progress SET state=?, heartbeat=?", (message, time.time()))


def tick(db):
    if reason := blocked():
        report(db, reason)
        return
    if db.execute("SELECT helper FROM pairing").fetchone()[0] != 1:
        raise ValueError("Expected the route worker database")
    ox, oy, cursor, last_x, last_y = db.execute("SELECT ox,oy,cursor,x,y FROM progress").fetchone()
    # Recover a committed cell if publication was interrupted.
    if last_x is not None and not (GAME / str(last_x) / f"{last_y}.atlas").exists():
        raw, = db.execute("SELECT data FROM results WHERE x=? AND y=?", (last_x, last_y)).fetchone()
        ride.write_cell(GAME, last_x, last_y, ride.pack(last_x, last_y, raw, ""))
    cell = pair.next_job(db, (ox, oy), cursor)
    if not cell:
        report(db, "Complete")
        return
    index, x, y = cell
    label = "Strava" if index is None else "Spiral"
    report(db, f"{label} · mapping {x} / {y}")
    try:
        result = prepare(db, label, x, y)
    except Exception:
        # Move an unavailable route behind the others without giving up ownership.
        if index is None and not blocked():
            with db:
                db.execute("UPDATE reserved SET seq=(SELECT max(seq)+1 FROM reserved) WHERE x=? AND y=?", (x, y))
        raise
    if not result:
        report(db, blocked() or "Interrupted")
        return
    raw, packed, used = result
    spiral.save(db, cell, raw, used)
    ride.write_cell(GAME, x, y, packed)
    report(db, f"{label} · saved {x} / {y}")


def prepare(db, label, x, y):
    scene = planet.scene(spiral.SOURCE, x, y, None)
    if blocked():
        return None
    details = scene["details"]
    used = bool(details.get("ground") and any(o["kind"] == "building" for o in scene["tile"]["objects"]))
    if used:
        report(db, f"{label} · Qwen4 {x} / {y}")
        details["look"] = classify(details["ground"])
        details["model"] = MODEL
    raw = zlib.compress(build.encode(scene), 4)
    packed = ride.pack(x, y, raw, "")
    return raw, packed, used


def main(action):
    if action == "panel":
        from .panel import panel

        panel(helper=True)
        return
    if action == "setup":
        with spiral.worker_lock(), closing(sqlite3.connect(spiral.DB)) as db:
            plan = json.loads((spiral.ROOT / "plan.json").read_bytes())
            print("Route worker paired", pair.configure(db, plan, True)[:12])
        return
    if action in ("pause", "resume"):
        spiral.control(action)
        return
    with closing(sqlite3.connect(spiral.DB.as_uri() + "?mode=rw", uri=True, timeout=30)) as db:
        if action == "status":
            print(spiral.status(db))
            print("Remaining priority cells:", db.execute("SELECT count(*) FROM reserved").fetchone()[0])
            return
        if action != "tick":
            raise ValueError("Expected setup, tick, pause, resume, panel or status")
        with spiral.worker_lock():
            try:
                tick(db)
            except Exception as exc:
                # The cursor stays put. Never log query URLs, raw tracks or model output.
                report(db, blocked() or f"Retry · {type(exc).__name__}")


if __name__ == "__main__":
    os.umask(0o077)
    main(sys.argv[1])
