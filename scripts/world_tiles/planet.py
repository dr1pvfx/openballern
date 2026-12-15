"""Partial extracts of open bulk datasets. All caches are bounded to one worker."""

from datetime import datetime, timedelta, timezone
from functools import lru_cache
import math
from pathlib import Path
import tempfile
from types import SimpleNamespace

from . import build

CREDIT = (
    "© OpenStreetMap contributors (ODbL) via Protomaps, https://osm.org/copyright"
    " · Mapzen terrain https://github.com/tilezen/joerd/blob/master/docs/attribution.md"
)
IMAGERY = (
    "ESA WorldCover project 2021 / Contains modified Copernicus Sentinel data (2021) "
    "processed by ESA WorldCover consortium. RGB adjusted, CC BY 4.0 "
    "https://creativecommons.org/licenses/by/4.0/"
)


@lru_cache(maxsize=1)
def session():
    import requests

    client = requests.Session()
    client.headers.update({"User-Agent": "Openballern Atlas (+https://github.com/dr1pvfx/openballern)"})
    return client


def download(url, limit, offset=None):
    headers = {"Accept-Encoding": "identity"}
    if offset is not None:
        headers["Range"] = f"bytes={offset}-{offset+limit-1}"
    with session().get(url, headers=headers, stream=True, timeout=40) as r:
        r.raise_for_status()
        if offset is not None:
            span = f"bytes {offset}-{offset+limit-1}/"
            if r.status_code != 206 or not r.headers.get("Content-Range", "").startswith(span):
                raise ValueError("Unexpected archive range")
        data = r.raw.read(limit + 1)
        if not data or len(data) > limit or (offset is not None and len(data) != limit):
            raise ValueError("Invalid source length")
        return data


@lru_cache(maxsize=1)
def vectors(day):
    from pmtiles.reader import Reader

    # One edition per UTC day. Try previous daily builds during publication outages.
    for age in range(1, 6):
        edition = (day - timedelta(days=age)).strftime("%Y%m%d")
        url = f"https://build.protomaps.com/{edition}.pmtiles"
        if session().head(url, timeout=30).status_code == 200:
            break
    else:
        raise RuntimeError("No recent Protomaps planet archive")

    @lru_cache(maxsize=48)
    def read(offset, length):
        if not 0 < length <= 6_000_000:
            raise ValueError("Invalid PMTiles block")
        return download(url, length, offset)

    reader = Reader(read)
    if reader.header()["max_zoom"] < 15:
        raise ValueError("Expected detailed building footprints")
    return reader, edition


def layers(data):
    """Translate Protomaps v4 to the builder's small OpenMapTiles subset."""
    import mapbox_vector_tile

    decoded = mapbox_vector_tile.decode(
        build.inflate(data, 32 << 20, 31), default_options={"y_coord_down": True}
    )
    for name in ("roads", "buildings", "landuse", "water", "pois"):
        if name not in decoded:
            continue
        content = decoded[name]
        groups = {}
        for feature in content["features"]:
            p = feature["properties"]
            k = p.get("kind")
            if p.get("is_tunnel"):
                continue
            if name == "buildings":
                if k != "building":
                    continue
                layer, props = "building", {"render_height": p.get("height") or 5}
            elif name == "roads":
                road = (p.get("kind_detail") or "").removesuffix("_link")
                # Closed circuits are visible road surfaces in virtual scenery.
                road = {"steps": "path", "raceway": "minor"}.get(road, road)
                layer, props = "transportation", {"class": road}
            elif name == "water":
                line = feature["geometry"]["type"].endswith("LineString")
                layer, props = ("waterway" if line else "water"), {}
            else:
                layer = "poi" if name == "pois" else "landuse"
                props = {"class": k}
            if build.BASE["category"](layer, props):
                groups.setdefault(layer, []).append(dict(properties=props, geometry=feature["geometry"]))
        for layer, features in groups.items():
            yield layer, dict(extent=content["extent"], features=features)


def objects(reader, x, y):
    # z14 omits most houses. Read four full-resolution children, clipping each
    # to its own extent before scaling coordinates into the parent.
    items = []
    for j in range(2):
        for i in range(2):
            data = reader.get(15, 2 * x + i, 2 * y + j)
            if not data:
                raise ValueError("Missing planet block")
            for obj in build.BASE["layer_objects"](layers(data)):
                obj["points"] = [[(i + u) / 2, (j + v) / 2] for u, v in obj["points"]]
                items.append(obj)
    priority = {"road": 0, "cycleway": 0, "water": 1, "river": 1, "path": 2, "tree": 4}
    items.sort(key=lambda o: priority.get(o["kind"], 3))
    remaining = 32000
    for n, obj in enumerate(items[:4000]):
        remaining -= len(obj["points"])
        if remaining < 0:
            return items[:n]
    return items[:4000]


@lru_cache(maxsize=64)
def dem(x, y):
    return download(f"https://s3.amazonaws.com/elevation-tiles-prod/terrarium/12/{x}/{y}.png", 1_000_000)


def heights(x, y):
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        for a, b in build.BASE["terrain_keys"](x, y):
            (folder / f"{a}-{b}.png").write_bytes(dem(a, b))
        return build.BASE["heights"](x, y, folder)


@lru_cache(maxsize=8)
def composite(lat, lon):
    import rasterio

    ns = f"{'N' if lat >= 0 else 'S'}{abs(lat):02}"
    ew = f"{'E' if lon >= 0 else 'W'}{abs(lon):03}"
    url = (
        "https://esa-worldcover-s2.s3.eu-central-1.amazonaws.com/rgbnir/2021/"
        f"{ns}/ESA_WorldCover_10m_2021_v200_{ns}{ew}_S2RGBNIR.tif"
    )
    response = session().head(url, timeout=30)
    if response.status_code == 404:
        return None
    response.raise_for_status()
    return rasterio.open(url)


def satellite(x, y):
    import numpy as np
    import rasterio
    from PIL import Image

    # Sample pixel centres in Web Mercator, including degree boundaries.
    centres = (np.arange(256) + 0.5) / 256
    lon = (x + centres) * 360 / 16384 - 180
    lat = np.degrees(np.arctan(np.sinh(math.pi * (1 - (y + centres) / 8192))))
    rgb = np.zeros((256, 256, 3), dtype="uint16")
    with rasterio.Env(
        GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR",
        GDAL_CACHEMAX=128 << 20,
        GDAL_HTTP_TIMEOUT="45",
        GDAL_HTTP_CONNECTTIMEOUT="15",
    ):
        for a in np.unique(np.floor(lat)):
            for b in np.unique(np.floor(lon)):
                ds = composite(int(a), int(b))
                if ds is None:
                    continue
                ii = np.where(np.floor(lon) == b)[0]
                jj = np.where(np.floor(lat) == a)[0]
                u = ((lon[ii] - b) * ds.width).astype(int).clip(0, ds.width - 1)
                v = ((a + 1 - lat[jj]) * ds.height).astype(int).clip(0, ds.height - 1)
                window = ((v.min(), v.max() + 1), (u.min(), u.max() + 1))
                patch = ds.read([1, 2, 3], window=window).transpose(1, 2, 0)
                rgb[np.ix_(jj, ii)] = patch[np.ix_(v - v.min(), u - u.min())]
    if not rgb.any():
        return None
    return Image.fromarray((255 * np.sqrt(np.minimum(1, rgb / 2950))).astype("uint8"))


CANOPY = (
    "Tree crowns estimated from Meta and WRI, Version 2 High Resolution Canopy Height Maps "
    "(2026), imagery © 2016 Vantor. CC BY 4.0 https://creativecommons.org/licenses/by/4.0/ "
    "https://registry.opendata.aws/dataforgood-fb-forestsv2/"
)


@lru_cache(maxsize=8)
def canopy_archive(a, b):
    import rasterio

    key = "".join(str(((a >> bit) & 1) + 2 * ((b >> bit) & 1)) for bit in reversed(range(10)))
    url = (
        "https://dataforgood-fb-data.s3.amazonaws.com/forests/v2/global/"
        f"dinov3_global_chm_v2_ml3/chm/{key}.tif"
    )
    response = session().head(url, timeout=30)
    if response.status_code == 404:
        return None
    response.raise_for_status()
    return rasterio.open(url)


def crowns(data, seed):
    import numpy as np
    from scipy.ndimage import gaussian_filter, maximum_filter, uniform_filter

    # Peaks in metres above ground. Thin dense stands uniformly to bound viewer memory.
    rng = np.random.default_rng(seed)
    smooth = gaussian_filter(np.where((data > 0) & (data <= 90), data, 0).astype("f"), 1.65)
    signal = smooth + rng.random(smooth.shape, dtype="f") * 0.02
    yy, xx = np.nonzero((smooth >= 3.5) & (signal == maximum_filter(signal, 13)))
    if not len(xx):
        return []
    if len(xx) > 5000:
        pick = rng.choice(len(xx), 5000, replace=False)
        xx, yy = xx[pick], yy[pick]
    height = smooth[yy, xx]
    density = uniform_filter((smooth > 2).astype("f"), 15)[yy, xx]
    width = np.clip(np.minimum(height * 0.64, 11 * np.sqrt(density.clip(0, 1))), 1.7, 12)
    return [
        [round((i + 0.5) / data.shape[1], 7), round((j + 0.5) / data.shape[0], 7), round(h, 1), round(w, 1)]
        for i, j, h, w in zip(xx.tolist(), yy.tolist(), height.tolist(), width.tolist())
    ]


def vegetation(tile):
    import rasterio

    x, y = tile["x"], tile["y"]
    with rasterio.Env(
        GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR",
        GDAL_CACHEMAX=128 << 20,
        GDAL_HTTP_TIMEOUT="45",
        GDAL_HTTP_CONNECTTIMEOUT="15",
    ):
        src = canopy_archive(x // 16, y // 16)
        if src is None:
            return {}
        size = src.width // 16
        window = rasterio.windows.Window((x % 16) * size, (y % 16) * size, size, size)
        data = src.read(
            1,
            window=window,
            out_shape=(2048, 2048),
            masked=True,
            resampling=rasterio.enums.Resampling.bilinear,
        ).filled(0)
    return place_trees(tile, crowns(data, x * 16384 + y))


def place_trees(tile, trees):
    """Combine the canopy peaks with mapped trees and clear road and building footprints."""
    if not trees:
        return {}
    widths = dict(road=5.7, path=2, cycleway=2, river=2)
    details = dict(trees=trees, points=[], ways=[])
    for obj in tile["objects"]:
        kind, points = obj["kind"], obj["points"]
        if kind == "tree":
            details["points"].append(["tree", *points[0]])
        if kind in widths:
            details["ways"].append([kind, widths[kind], points])
    build.enrich(tile, details, None)
    del details["ways"]
    details["canopy"] = datetime.now(timezone.utc).date().isoformat()
    return details


def scene(folder, x, y, model, host="127.0.0.1"):
    args = SimpleNamespace(
        source=folder,
        mbtiles=None,
        images=None,
        details=None,
        credit=build.BASE["CREDIT"],
        model=model,
        ollama_host=host,
        ollama_port=11434,
    )
    stem = folder / f"{x}-{y}"
    if stem.with_suffix(".detailz").exists():
        args.details = args.images = folder
        result = build.build(args, x, y)
        result["details"]["source"] = "local survey"
        return result

    reader, edition = vectors(datetime.now(timezone.utc).date())
    items = objects(reader, x, y)
    tile = dict(x=x, y=y, version=1, style="game", credit=CREDIT, objects=items, heights=heights(x, y))
    image = satellite(x, y)
    result = build.finish(args, tile, vegetation(tile), image, measure=False)
    result["details"]["source"] = edition
    return result
