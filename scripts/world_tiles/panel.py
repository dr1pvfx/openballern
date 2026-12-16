"""Private desktop controls. The map opens from a local file, with no web server."""

from contextlib import closing
import json
import sqlite3
import subprocess
import sys
import time
import webbrowser

from . import export, planet, spiral


def nearby(db, bounds, *, scenes=False):
    fields = "x,y,data" if scenes else "x,y"
    query = f"SELECT {fields} FROM results WHERE x BETWEEN ? AND ? AND y BETWEEN ? AND ?"
    rows = db.execute(query, bounds).fetchall()
    snapshot = spiral.SOURCE / "host-snapshot.db"
    if snapshot.exists():
        with closing(sqlite3.connect(snapshot.as_uri() + "?mode=ro", uri=True)) as host:
            rows.extend(host.execute(query, bounds))
    return rows


def fly(db, centre):
    x, y = centre
    rows = nearby(db, (x - 1, x + 1, y - 1, y + 1), scenes=True)
    if centre not in [(a, b) for a, b, _ in rows]:
        raise ValueError("This tile has not been built yet.")
    source = spiral.SOURCE
    point = source / "focus.json"
    home = json.loads(point.read_bytes()) if point.exists() else None
    focus = home if home and tuple(map(int, home)) == centre else [x + 0.5, y + 0.5]
    credits = planet.IMAGERY + "\n" + planet.CANOPY
    if (source / "credits").exists():
        credits += "\n" + (source / "credits").read_text(encoding="utf8")
    route = source / "loop.gpx"
    html = spiral.ROOT / "Flight.html"
    export.viewer(
        rows,
        html,
        spiral.ROOT / "web/bundle.js",
        "Atlas",
        focus,
        route if focus == home and route.exists() else None,
        credits,
    )
    return html


def panel(helper=False):
    import tkinter as tk
    from tkinter import messagebox

    font = "Helvetica" if helper else "Segoe UI"
    win = tk.Tk()
    win.title("Openballern Atlas")
    win.resizable(False, False)
    ink, mint, lime, dim = "#102326", "#e7f3ed", "#cbfc7c", "#9eb5b3"
    win.configure(bg=ink, padx=24, pady=20)
    win.option_add("*Font", "Helvetica 13" if helper else "{Segoe UI} 11")
    win.option_add("*Label.Background", ink)
    win.option_add("*Label.Foreground", mint)
    tk.Label(text="OPENBALLERN     /     QWEN 4", fg=lime, font=(font, 10, "bold")).pack(anchor="w")
    stats = tk.Label(text="World atlas", font=(font, 24, "bold"))
    stats.pack(anchor="w", pady=(0, 4))
    info = tk.Label(fg=dim)
    info.pack(anchor="w")
    state = tk.Label(wraplength=390, justify="left")
    state.pack(anchor="w", pady=(2, 14))
    action = tk.Button(bg=lime, fg=ink, relief="flat", cursor="hand2", pady=9, font=(font, 12, "bold"))
    action.pack(fill="x")
    tk.Label(text="Choose a mapped tile to fly", fg=dim).pack(anchor="w", pady=(18, 8))
    board = tk.Canvas(width=399, height=231, bg=ink, highlightthickness=0, cursor="crosshair")
    board.pack()
    bar = tk.Frame(bg=ink)
    bar.pack(fill="x", pady=(8, 0))
    data = {}
    grid = {}
    centre = None
    tile_size = 21

    def button(name, fn):
        tk.Button(
            bar, text=name, fg=ink if helper else mint, bg="#27464a", relief="flat", cursor="hand2", padx=10, pady=5, command=fn
        ).pack(side="left", padx=(0, 5))

    def origin():
        return data["ox"], data["oy"]

    def latest():
        return (data["x"], data["y"]) if data["total"] else origin()

    def draw():
        if not data:
            return
        board.delete("all")
        grid.clear()
        x, y = centre or latest()
        w, h = 399 // tile_size, 231 // tile_size
        left, top = x - w // 2, y - h // 2
        with closing(sqlite3.connect(spiral.DB)) as db:
            bounds = (left, left + w - 1, top, top + h - 1)
            cells = set(nearby(db, bounds))
        for j in range(h):
            for i in range(w):
                key = (left + i, top + j)
                a, b = i * tile_size, j * tile_size
                color = "#22383c"
                if key in cells:
                    grid[i, j] = key
                    color = lime if key == latest() else "#539986"
                board.create_rectangle(
                    a,
                    b,
                    a + tile_size - 1,
                    b + tile_size - 1,
                    fill=color,
                    outline=mint if key == origin() else ink,
                )

    def toggle():
        if spiral.PAUSE.exists():
            spiral.control("resume")
            if not helper:
                subprocess.Popen([sys.executable, "-m", "scripts.world_tiles.spiral", "run"], cwd=spiral.ROOT)
        else:
            spiral.control("pause")
        action.configure(text="Resume mapping" if spiral.PAUSE.exists() else "Pause for gaming")

    def navigate(target):
        nonlocal centre
        centre = target
        draw()

    def zoom(size):
        nonlocal tile_size
        tile_size = min(21, max(3, size))
        draw()

    def open_cell(event):
        selected = grid.get((event.x // tile_size, event.y // tile_size))
        if selected:
            try:
                with closing(sqlite3.connect(spiral.DB)) as db:
                    html = fly(db, selected)
                webbrowser.open(html.as_uri())
                navigate(selected)
            except Exception as exc:
                messagebox.showerror("Cannot open flight", str(exc))

    def refresh():
        try:
            with closing(sqlite3.connect(spiral.DB)) as db:
                current = spiral.status(db)
                delivery = db.execute("SELECT 1 FROM sqlite_master WHERE name='outbox'").fetchone()
                if delivery:
                    queued = db.execute("SELECT COUNT(*) FROM outbox").fetchone()[0]
                    retries = db.execute("SELECT COUNT(*) FROM outbox WHERE attempts>0").fetchone()[0]
                if helper:
                    pending = db.execute("SELECT COUNT(*) FROM reserved").fetchone()[0]
            redraw = data.get("total") != current["total"]
            data.update(current)
            stats.configure(text=f"{data['total']:,} tiles mapped")
            if helper:
                phase = f"{pending:,} Strava tiles left" if pending else "World spiral"
                info.configure(text=f"{data['classified']:,} with Qwen   /   {phase}")
                message = data["state"]
                if spiral.PAUSE.exists():
                    message = "Paused" if message == "Paused" else "Pause requested"
                elif message == "Paused":
                    message = "Resuming on next scheduled run"
                elif time.time() - data["heartbeat"] > 600:
                    message = "Waiting for scheduled worker"
            else:
                info.configure(text=f"{data['classified']:,} with Qwen   /   Home outlined   /   Latest in lime")
                if delivery:
                    text = f"{data['classified']:,} Qwen   /   {data['total'] - queued:,} synced   /   {queued:,} pending"
                    info.configure(text=text + (f" ({retries:,} retry)" if retries else ""))
                stale = time.time() - data["heartbeat"] > 50
                message = "No heartbeat. Pause and resume to restart." if stale else data["state"]
            state.configure(text=message)
            action.configure(text="Resume mapping" if spiral.PAUSE.exists() else "Pause for gaming")
            if redraw:
                draw()
        except sqlite3.Error:
            state.configure(text="Waiting for the local worker…")
        win.after(1000, refresh)

    button("Home", lambda: navigate(origin()) if data else None)
    button("Latest", lambda: navigate(None))
    button("−", lambda: zoom(tile_size // 2))
    button("+", lambda: zoom(tile_size * 2))
    board.bind("<Button-1>", open_cell)
    action.configure(command=toggle)
    refresh()
    win.mainloop()
