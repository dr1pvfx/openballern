"""Write a self-contained offline viewer with no analytics or external requests."""

import base64
import json
import math
import zlib
from pathlib import Path
import xml.etree.ElementTree as ET

from . import geometry
from .prepare import project


def viewer(rows, output, bundle, title, focus=None, route=None, credits="", *, corridor=False):
    folder = Path(__file__).parent
    tiles, coords = [], []
    for x, y, raw in rows:
        if corridor and len(tiles) >= 128:
            raise ValueError("Split long corridors into packs of at most 128 tiles")
        if not corridor and len(tiles) >= 9:
            raise ValueError("Select at most nine neighbouring tiles for one viewer")
        coords.append((x, y))
        tiles.append(base64.b64encode(zlib.compress(geometry.scene(raw))).decode())
    if not tiles:
        raise ValueError("No completed tiles")
    if not corridor and any(max(axis) - min(axis) > 2 for axis in zip(*coords)):
        raise ValueError("Select a neighbourhood within a 3 by 3 tile window")
    if not focus:
        focus = [v + 0.5 for v in coords[0]]
    if tuple(map(math.floor, focus)) not in coords:
        raise ValueError("Focus outside selected tiles")
    line = []
    if route:
        segments = list(ET.parse(route).iterfind(".//{*}trkseg"))
        if len(segments) != 1:
            raise ValueError("Select one continuous GPX track segment")
        for point in segments[0].iterfind("{*}trkpt"):
            x, y = project(float(point.get("lon")), float(point.get("lat")))
            if (int(x), int(y)) not in coords:
                raise ValueError("Route leaves map")
            if not line or line[-1] != (x, y):
                line.append((x, y))
        if len(line) < 2:
            raise ValueError("Need a rideable track")
    data = dict(tiles=tiles, title=title, focus=focus, line=line, credits=credits)
    if corridor:
        if not line or len(set(coords)) != len(coords):
            raise ValueError("A corridor requires a route and unique tiles")
        data["cells"] = coords
    license_text = (bundle.parent / "node_modules/three/LICENSE").read_text(encoding="utf8")
    script = "/*\n" + license_text + "*/\n" + bundle.read_text(encoding="utf8")
    html = (folder / "view.html").read_text(encoding="utf8").replace("__CODE__", script)
    html = html.replace("__DATA__", json.dumps(data, allow_nan=False).replace("<", r"\u003c"))
    output.write_text(html, encoding="utf8")
