"""Refine completed Atlas tiles with independent survey layers, entirely offline."""

import argparse
import base64
from collections import Counter
import io
import json
import math
from pathlib import Path
import re

from . import build, geometry, prepare, ride
from .pro_osm import FURNITURE

CREDITS = {
    "HH": "Hamburg LGV, DOP 2024, Daten geändert, www.govdata.de/dl-de/by-2-0",
    "SH": "© GeoBasis-DE/LVermGeo SH DOP20, CC BY 4.0, Quelle verändert",
    "NI": "© GeoBasis-DE/LGLN 2026 DOP20, CC BY 4.0, Daten geändert",
    "ES": "Ortofotos PNOA máxima actualidad © Instituto Geográfico Nacional de España, CC BY 4.0, adaptadas",
    "FR": "BD ORTHO® © IGN France, Géoplateforme, Licence Ouverte 2.0, modifiée",
    "JP": "Source: Geospatial Information Authority of Japan, seamless photography, resampled, maps.gsi.go.jp/help/use.html",
    "RP": "©GeoBasis-DE / LVermGeoRP (2026), dl-de/by-2-0, http://www.lvermgeo.rlp.de [Daten bearbeitet]",
    "ZA": "City of Cape Town, Aerial Imagery 2024, resampled, capetown.gov.za/General/Terms-of-use-open-data",
    "US": "USGS The National Map, USDA NAIP, resampled",
}
COVER = {
    "garden",
    "village_green",
    "allotments",
    "scrub",
    "heath",
    "flowerbed",
    "orchard",
    "vineyard",
    "wetland",
    "meadow",
    "grassland",
    "pitch",
    "beach",
    "sand",
    "bare_rock",
    "scree",
    "cemetery",
    "residential",
    "industrial",
    "commercial",
    "retail",
}
SURFACES = {"paved", "asphalt", "concrete", "paving_stones", "sett", "cobblestone"}
LOOSE = {"unpaved", "gravel", "fine_gravel", "sand", "ground", "earth", "dirt", "compacted", "grass"}
SHAPES = {"flat": 0, "gabled": 1, "hipped": 2, "half-hipped": 2, "pyramidal": 3}


def text(value):
    return "".join(c for c in value if c.isprintable())[:48]


def road_layers(ways):
    lines, streets, seen = [], [], set()
    budget = 64000
    for kind, width, path, name, surface, bridge in ways:
        if len(lines) >= 5000 or len(path) > min(1024, budget) or len(path) < 2:
            continue
        kind = kind.removesuffix("_link")
        label = kind, tuple(map(tuple, path))
        if label in seen:
            continue
        seen.add(label)
        entry = {"index": len(lines)}
        if name and kind not in ("rail", "wall", "fence", "hedge"):
            entry["name"] = text(name)
        if surface in SURFACES or surface in LOOSE:
            entry["surface"] = "paved" if surface in SURFACES else "unpaved"
        if bridge:
            entry["bridge"] = True
        if len(entry) > 1:
            streets.append(entry)
        lines.append(["footway" if kind == "steps" else kind, width, path])
        budget -= len(path)
    return lines, streets


def vectors(source, cache, x, y):
    """Read the unsimplified class and name before the base map flattens them."""
    import mapbox_vector_tile
    from shapely import clip_by_rect, get_parts
    from shapely.geometry import shape

    ways, points, areas = [], [], []
    budget = 32000
    for j in range(2):
        for i in range(2):
            name = f"15-{x*2+i}-{y*2+j}.pbf"
            path = source / name if (source / name).is_file() else cache / name
            raw = build.inflate(path.read_bytes(), 32 << 20, 31)
            layers = mapbox_vector_tile.decode(raw, default_options={"y_coord_down": True})
            for layer in ("roads", "landuse", "places", "pois"):
                if layer not in layers:
                    continue
                size = layers[layer]["extent"]

                def project(u, v):
                    return [round((i + u / size) / 2, 7), round((j + v / size) / 2, 7)]

                for row in layers[layer]["features"]:
                    props, geom = row["properties"], row["geometry"]
                    k = props.get("kind")
                    if layer in ("pois", "places"):
                        if geom["type"] != "Point" or (layer == "pois" and k not in FURNITURE):
                            continue
                        u, v = geom["coordinates"]
                        if 0 <= u < size and 0 <= v < size:
                            if layer == "places" and props.get("name"):
                                points.append(dict(kind="place", name=text(props["name"]), xy=project(u, v)))
                            elif k in FURNITURE:
                                points.append(dict(kind=k, xy=project(u, v)))
                        continue
                    if layer == "roads":
                        if props.get("is_tunnel"):
                            continue
                        detail = props.get("kind_detail", "")
                        style = prepare.road({"highway": detail})
                        if k == "rail":
                            style = ("rail", 1.5)
                        elif detail == "raceway":
                            style = ("minor", 10)
                        elif detail in ("bridleway", "corridor"):
                            style = ("path", 2)
                        if not style:
                            continue
                    elif k not in COVER or budget < 3 or len(areas) >= 2000:
                        continue
                    clipped = clip_by_rect(shape(geom), 0, 0, size, size)
                    for part in get_parts(clipped):
                        if layer == "roads" and part.geom_type == "LineString" and part.length > 0:
                            line = [project(*pt) for pt in part.coords]
                            ways.append(
                                [*style, line, props.get("name", ""), "", bool(props.get("is_bridge"))]
                            )
                        elif layer == "landuse" and part.geom_type == "Polygon" and not part.interiors:
                            ring = list(part.simplify(1.0).exterior.coords)[:-1]
                            if 3 <= len(ring) <= min(budget, 256) and len(areas) < 2000:
                                areas.append(dict(kind=k, path=[project(*pt) for pt in ring]))
                                budget -= len(ring)
    return ways, points, areas


def photo(source, cache, x, y, old):
    """Composite only valid pixels. Keep Sentinel or survey pixels in gaps."""
    from PIL import Image
    import numpy as np

    original = Image.open(io.BytesIO(base64.b64decode(old))).convert("RGB") if old else None
    if original and original.width >= 1024:
        return original, set()
    side = 1024
    image = original.resize((side, side)) if original else None
    credits = set()

    def paste(patch, code, left=0, top=0):
        nonlocal image
        data = np.asarray(patch.convert("RGB"), dtype="int16")
        r, g, b = data.transpose(2, 0, 1)
        valid = (r + g + b > 12) & (r + g + b < 754) & ~((r - g > 85) & (b - g > 85))
        if valid.mean() < 0.01:
            return
        if image is None:
            if patch.width != side or valid.mean() < 0.99:
                return
            image = patch.convert("RGB")
        image.paste(patch, (left, top), Image.fromarray(valid))
        credits.add(code)

    broad = source / f"{x//8}-{y//8}-SH11.jpg"
    if broad.exists():
        a, b = (x % 8) * 512, (y % 8) * 512
        paste(Image.open(broad).crop((a, b, a + 512, b + 512)).resize((side, side)), "SH")
    block = source / f"{x//4}-{y//4}-SH12.jpg"
    if block.exists():
        a, b = (x % 4) * 512, (y % 4) * 512
        paste(Image.open(block).crop((a, b, a + 512, b + 512)).resize((side, side)), "SH")
    for code in ("NI", "HH", "FR", "ES", "RP", "ZA"):
        f = source / f"{x}-{y}-{code}.jpg"
        if f.exists():
            patch = Image.open(f)
            if patch.size != (side, side):
                raise ValueError("Invalid ortho size")
            paste(patch, code)
    for i in range(2):
        for j in range(2):
            u, v = 2 * x + i, 2 * y + j
            for provider in ("US", "JP"):
                f = source / f"{u}-{v}-{provider}15.jpg"
                if f.exists():
                    paste(Image.open(f).resize((512, 512)), provider, i * 512, j * 512)
            code = cache.get(f"{u}/{v}")
            if code:
                f = cache["root"] / "15" / str(u) / f"{v}.jpg"
                if f.exists():
                    paste(Image.open(f).resize((512, 512)), code, i * 512, j * 512)
    return (image if credits else original), credits


def number(value):
    try:
        n = float(value.removesuffix(" m"))
        return n if math.isfinite(n) and 0 < n <= 1000 else None
    except (ValueError, AttributeError):
        return None


def colour(value):
    if re.fullmatch("#[0-9a-fA-F]{6}", value):
        return value.lower()
    return {
        "red": "#af5540",
        "grey": "#858584",
        "gray": "#858584",
        "black": "#383c40",
        "white": "#eeeae1",
        "brown": "#805548",
        "green": "#63836d",
        "yellow": "#edd79d",
    }.get(value)


def houses(objects, houses, image, survey=()):
    """Match by footprint overlap, never guess a neighbouring house's attributes."""
    import numpy as np
    from PIL import Image, ImageDraw
    from shapely import Polygon, STRtree

    def index(rows):
        footprints = [Polygon(ring).buffer(0) for ring, _ in rows]
        return rows, footprints, STRtree(footprints)

    sources = [index(rows) for rows in (houses, survey) if rows]
    roofs, facades = [], []
    matches = 0
    pixels = np.asarray(image) if image is not None and image.width >= 512 else None
    for i, obj in enumerate(objects):
        if obj["kind"] != "building":
            continue
        ring = obj["points"]
        tags = {}
        if sources:
            poly = Polygon(ring).buffer(0)
        for rows, footprints, tree in sources:
            score, match = 0.55, None
            for j in tree.query(poly):
                overlap = poly.intersection(footprints[j]).area
                if overlap > score * max(poly.area, footprints[j].area):
                    score = overlap / max(poly.area, footprints[j].area)
                    match = rows[j][1]
            if match:
                tags.update(match)
                if rows is survey:
                    matches += 1
        tint = colour(tags.get("roof:colour", ""))
        if pixels is not None and not tint:
            uv = np.array(ring) * image.width
            x, y = np.floor(uv.min(axis=0)).astype(int)
            a, b = np.ceil(uv.max(axis=0)).astype(int)
            if a - x >= 3 and b - y >= 3:
                mask = Image.new("1", (a - x, b - y))
                ImageDraw.Draw(mask).polygon([tuple(pt) for pt in uv - [x, y]], fill=1)
                patch = pixels[y:b, x:a][np.asarray(mask)].astype(int)
                # Screen shadows, canopy and white survey borders.
                r, g, blue = patch.T
                good = patch[(r + g + blue > 120) & (r + g + blue < 730) & (g < r * 1.12 + 5)]
                if len(good) >= max(5, len(patch) * 0.4):
                    tint = "#%02x%02x%02x" % tuple(np.median(good, axis=0).astype(int))
        if tint:
            obj["color"] = tint
        height = number(tags.get("height"))
        floors = number(tags.get("building:levels"))
        shape = SHAPES.get(tags.get("roof:shape"), -1)
        rise = number(tags.get("roof:height")) or 0
        if not height and floors and obj["height"] == 5:
            height = floors * 3 + rise
        if height and 1 <= height <= 1000:
            obj["height"] = height
        if shape >= 0:
            mid = [round(sum(axis) / len(ring), 7) for axis in zip(*ring)]
            top = obj["height"]
            roofs.append(
                [
                    i,
                    *mid,
                    shape,
                    top,
                    min(rise or top * 0.22, top * 0.5) if shape else 0,
                    int(tint[1:], 16) if tint else -1,
                ]
            )
        facade = dict(index=i)
        paint = colour(tags.get("building:colour", ""))
        if paint:
            facade["paint"] = paint
        material = tags.get("building:material")
        if material in ("brick", "plaster", "concrete"):
            facade["material"] = material
        elif tags.get("building") in ("industrial", "warehouse", "factory"):
            facade["material"] = "industrial"
        if len(facade) > 1:
            facades.append(facade)
    return roofs, facades, matches


def length(ways):
    return sum(
        math.dist(a, b)
        for kind, _, line, *_ in ways
        if kind not in ("rail", "wall", "hedge", "fence")
        for a, b in zip(line, line[1:])
    )


def trees(original, surveyed, y):
    """Snap nearby canopy peaks to surveyed trunk positions, keeping measured crowns."""
    from scipy.spatial import cKDTree

    if not surveyed:
        return
    scale = 40075016.686 / 16384 / math.cosh(math.pi * (1 - (y + 0.5) / 8192))
    index = cKDTree([t[:2] for t in original]) if original else None
    used = set()
    for x, v in sorted(surveyed):
        if index is not None:
            distance, nearest = index.query((x, v), distance_upper_bound=4 / scale)
            if distance < 4 / scale and nearest not in used:
                original[nearest][:2] = [x, v]
                used.add(nearest)
                continue
        if len(original) < 20000:
            original.append([x, v, 0, 0])


def refine(scene, regional, layers, image, credits, survey=()):
    tile = scene["tile"]
    ways, points, areas = layers
    lamps = {tuple(p) for p in scene["lamps"]}
    trunks = set()
    houses_by_ring, furniture = {}, {}
    local = []
    for data in regional:
        local.extend(data["ways"])
        for ring, tags in data["houses"]:
            houses_by_ring[tuple(map(tuple, ring))] = tags
        for kind, u, v in data["points"]:
            if kind == "street_lamp":
                lamps.add((u, v))
            elif kind == "tree":
                trunks.add((u, v))
            else:
                furniture[kind, u, v] = dict(kind=kind, xy=[u, v])
    # Geofabrik extracts overlap along state lines. Prefer a complete raw
    # network with widths and surfaces, but never let a sliver mask a tile.
    if local:
        local = road_unique(local)
        if length(local) >= 0.9 * length(ways):
            ways = local
        else:
            ways.extend(row for row in local if row[0] in ("wall", "hedge", "fence"))
    old = scene["ways"]
    if old and length(ways) < 0.90 * length(old):
        ways = [[*row, "", "", False] for row in old]
    lines, streets = road_layers(ways)
    if not any(w[0] not in ("rail", "hedge", "wall", "fence") for w in lines):
        lines = [w for w in lines if w[0] != "rail"]
        streets = []
    scene["ways"] = lines
    trees(scene["trees"], trunks, tile["y"])
    for point in points:
        if point["kind"] == "street_lamp":
            lamps.add(tuple(point["xy"]))
        else:
            furniture.setdefault((point["kind"], *point["xy"]), point)
    scene["lamps"] = sorted(lamps)[:4000]
    roofs, facades, matches = houses(tile["objects"], list(houses_by_ring.items()), image, survey)
    scene["pro"] = dict(
        version=1,
        streets=streets,
        points=list(furniture.values())[:4000],
        areas=areas,
        roofs=roofs,
        facades=facades,
    )
    if credits:
        jpeg = io.BytesIO()
        image.save(jpeg, "JPEG", quality=86)
        scene["ground"] = base64.b64encode(jpeg.getvalue()).decode()
    source = "PRO · © OpenStreetMap contributors via Protomaps, Geofabrik and OSM extracts, ODbL 1.0, osm.org/copyright"
    if survey:
        source += (
            " · Freie und Hansestadt Hamburg LGV LoD2-DE 2026, Daten geändert, www.govdata.de/dl-de/by-2-0"
        )
    extra = " · ".join([source] + [CREDITS[c] for c in sorted(credits)])
    if len(scene["credits"]) == 4:
        scene["credits"][-1] += " · " + extra
    else:
        scene["credits"].append(extra)
    if len(scene["credits"][-1].encode()) > 2048:
        raise ValueError("Exceeded credit budget")
    return dict(
        ways=len(lines),
        named=sum("name" in w for w in streets),
        surfaces=sum("surface" in w for w in streets),
        areas=len(areas),
        lamps=len(scene["lamps"]),
        trees=len(scene["trees"]),
        trunks=len(trunks),
        points=len(scene["pro"]["points"]),
        matched=matches,
        solids=len(scene["solids"]),
        facades=len(facades),
        roofs=len(roofs),
        tinted=sum("color" in obj for obj in tile["objects"] if obj["kind"] == "building"),
    )


def road_unique(ways):
    return list({(w[0], tuple(map(tuple, w[2]))): w for w in ways}.values())


def surveyed_buildings(scene, solids, credit):
    """Use a complete cell of prepared CityGML faces, never a clipped route strip."""
    from shapely import Point, STRtree

    if not credit.strip() or not 1 <= len(solids) <= 5000:
        raise ValueError("Expected credited, complete survey within the building budget")
    tile, overlay = scene["tile"], scene["pro"]
    scale = 40075016.686 / 16384 / math.cosh(math.pi * (1 - (tile["y"] + 0.5) / 8192))
    buildings = [(i, o) for i, o in enumerate(tile["objects"]) if o["kind"] == "building"]
    facades = {f["index"]: f for f in overlay["facades"]}

    def center(points, unit=1):
        return Point(*(sum(axis) / (unit * len(points)) for axis in list(zip(*points))[:2]))

    index = STRtree([center(o["points"]) for _, o in buildings])
    faces, styles = [], []
    for outline, roofs, walls, *extra in solids:
        if len(outline) < 3 or not roofs or not walls:
            raise ValueError("Incomplete building survey")
        # Same bounded correspondence as the ride replay. Keep measured roof
        # tint separate from wall paint, even when the footprint is replaced.
        near = index.query_nearest(center(outline, 100000), max_distance=5 / scale, all_matches=False)
        i, obj = buildings[near[0]] if len(near) else (None, {})
        if i in facades:
            styles.append(dict(facades[i], index=len(faces)))
        faces.append([outline, roofs, walls, (extra[0] if extra else None) or obj.get("color")])
    overlay["solidFacades"] = styles
    scene["solids"] = faces
    if not any(credit in item for item in scene["credits"]):
        if len(scene["credits"]) < 4:
            scene["credits"].append(credit)
        else:
            scene["credits"][-1] += " · " + credit
    if any(len(item.encode()) > 2048 for item in scene["credits"]):
        raise ValueError("Exceeded credit budget")


def pack(scene):
    raw = build.encode(scene)
    if len(raw) > 8 << 20:
        raise ValueError("Exceeded expanded Atlas budget")
    data = geometry.compress(raw, native=True)
    if len(data) > 2 << 20:
        raise ValueError("Exceeded native Atlas budget")
    return data


def run(root, vector_cache, ortho_cache, keys, buildings=None, credit=""):
    photos = {}
    if ortho_cache:
        photos = json.loads((ortho_cache / "sources.json").read_bytes())["tiles"]
        photos["root"] = ortho_cache
    counts, failures = Counter(), []
    (root / "Atlas").mkdir(parents=True, exist_ok=True)
    with (root / "report.jsonl").open("a") as report:
        for i, (x, y) in enumerate(keys):
            if not all(type(v) is int and 0 <= v < 16384 for v in (x, y)):
                raise ValueError("Invalid address")
            try:
                raw = (root / "Original" / f"{x}-{y}.atlas").read_bytes()
                scene = json.loads(geometry.expand(build.inflate(raw, 8 << 20, -15), 8 << 20))
                if (scene["tile"]["x"], scene["tile"]["y"]) != (x, y):
                    raise ValueError("Source address mismatch")
                regional = [
                    json.loads(f.read_bytes()) for f in sorted((root / "Surveys").glob(f"*/{x}-{y}.json"))
                ]
                layers = vectors(root / "Source", vector_cache, x, y)
                image, sources = photo(root / "Source", photos, x, y, scene.get("ground"))
                lod = root / "LoD2" / f"{x}-{y}.json"
                survey = [json.loads(row) for row in lod.read_text().splitlines()] if lod.exists() else []
                stats = refine(scene, regional, layers, image, sources, survey)
                if buildings:
                    path = buildings / f"{x}-{y}.detailz"
                    if path.is_file():
                        solids = json.loads(build.inflate(path.read_bytes(), 48 << 20))["solids"]
                        if solids:
                            surveyed_buildings(scene, solids, credit)
                            stats["solids"] = len(solids)
                data = pack(scene)
                ride.write_cell(root / "Atlas", x, y, data)
                counts.update(stats)
                print(
                    json.dumps(dict(x=x, y=y, bytes=len(data), photo=sorted(sources), **stats)),
                    file=report,
                    flush=True,
                )
            except Exception as exc:
                failures.append([x, y])
                print("Failed", x, y, repr(exc), flush=True)
            if i % 50 == 0:
                print(i + 1, "of", len(keys), flush=True)
    print(dict(counts), flush=True)
    if failures:
        (root / "failed.json").write_text(json.dumps(failures))
        raise SystemExit(f"{len(failures)} tiles failed, see failed.json")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--keys", type=Path)
    parser.add_argument("--vectors", type=Path)
    parser.add_argument("--ortho", type=Path)
    parser.add_argument("--buildings", type=Path, help="Full-cell .detailz building surveys from prepare")
    parser.add_argument("--building-credit", default="")
    args = parser.parse_args()
    if args.buildings and (not args.buildings.is_dir() or not args.building_credit.strip()):
        parser.error("--buildings requires an existing folder and --building-credit")
    run(
        args.root,
        args.vectors or args.root / "Source",
        args.ortho,
        json.loads((args.keys or args.root / "keys.json").read_bytes()),
        args.buildings,
        args.building_credit,
    )
