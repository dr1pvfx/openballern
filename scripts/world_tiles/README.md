# Build an offline world

A coordinator holds a local SQLite database. Workers claim one zoom-14 tile at a time and send back a compressed scene. The coordinator needs no model or GPU. Workers can run on a single machine, on several machines with the same read-only sources, or alongside a separate Ollama machine. No public tile service is polled.

There are two outputs.

* Import the **Game → Normal** JSON using [Map Studio](../../MapStudio.md#generate-with-your-own-assistant). It contains terrain, simplified mapped features, building heights and available roof colours. A ride's GPX still controls its gradient.
* Open the **HTML** in a current WebGL 2 browser. It embeds Three.js, the scene and any supplied GPX. The browser builds indexed meshes in 180 m blocks, skips distant blocks and stops drawing while stationary. Survey faces, additional vegetation, aerial texture, individual road widths and model-assisted facade choices stay in this viewer. No server, model or internet connection is needed to explore.

## Try a bundled tile

Run from the repository root. This small example uses Python 3.9+ and the bundled Hamburg scenery. For real runs, use a durable private directory outside the checkout for the database and outputs. A snapshot name identifies **one** source revision and recipe including credits, model, preparation options and code revision. Use the same settings on every worker and a new database for a different recipe.

```sh
work=.build/atlas
mkdir -p "$work"
printf '[[8647,5292]]\n' > "$work/tiles.json"
atlas() { python3 -B -m scripts.world_tiles "$@"; }
atlas seed --db "$work/region.db" --snapshot example-1 --tiles "$work/tiles.json"
scripts/heavy -- python3 -B -m scripts.world_tiles run --db "$work/region.db" \
  --snapshot example-1 --source Resources/RSVE/Maps \
  --credit 'OpenFreeMap · © OpenMapTiles · © OpenStreetMap contributors ODbL https://osm.org/copyright · Mapzen terrain (EU-DEM)'
atlas status --db "$work/region.db"
atlas export --db "$work/region.db" --out "$work/game"
```

Build the viewer bundle once using Node and npm. Keep the bundle beside its node_modules so the exporter can embed the Three.js licence.

```sh
npm install --prefix "$work/web" --no-audit --no-fund three@0.187.0 esbuild@0.28.2
NODE_PATH="$PWD/$work/web/node_modules" scripts/heavy -- "$work/web/node_modules/.bin/esbuild" \
  scripts/world_tiles/view.js --bundle --minify --outfile="$work/web/bundle.js"
atlas export --db "$work/region.db" --tiles "$work/tiles.json" --title 'Hamburg' \
  --bundle "$work/web/bundle.js" --out "$work/flight.html"
```

Select at most a 3 × 3 window per viewer. Supply adjacent tiles for movement between them. Optional `--focus X Y` uses fractional zoom-14 XYZ coordinates. Add `--route segment.gpx` for one continuous track inside the selected area and `--credits sources.txt` for detailed attribution. Fly with WASD, drag to look, use Q/E for altitude, Shift for speed, and click the mini-map to jump. Ride follows the supplied track at 22 km/h. Space pauses and the slider seeks.

## Prepare a region

Python 3.13 was used for the optional geodata tools. Install in a local virtual environment and use its interpreter for the commands below.

```sh
python3 -m venv .build/atlas-env
. .build/atlas-env/bin/activate
python3 -m pip install Pillow 'mapbox-vector-tile>=2,<3' 'shapely>=2,<3' scipy pyproj osmium lxml rasterio
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
```

* Seed with a Map Studio `--tiles tiles.json` list, `--gpx course.gpx`, or `--mbtiles region.mbtiles`. The latter streams existing zoom-14 rows in batches of 2,048 and flips TMS row numbers to XYZ. Re-seeding skips existing jobs. Split large archives into regional databases to limit disk, backup and recovery costs. This pipeline does not obtain global imagery or generate ocean jobs absent from your input.
* For vector builds, use an OpenMapTiles-schema vector archive with `--mbtiles` **also on the worker**, or supply XYZ `x-y.pbf` files in `--source`. The same directory must contain zoom-12 Terrarium `x-y.png` elevation tiles, including neighbours for shared edges as in [map-tiles.py](../map-tiles.py). A premade `x-y.map` takes precedence over loose PBF. The game's geometry and terrain limits apply. Keep the builder and its sibling scripts together. Use bulk-licensed archives for large jobs. Do not feed public map endpoints into a continuous downloader.
* For additional detail, run the following once per small regional list. All three source flags are optional. The OSM extract supplies mapped trunks, lamps, paths, roads, mapped sidewalks and barriers. CityGML support uses the [regional survey reader](../rsve-survey.py) for LoD2 buildings with EPSG:25832 coordinates, metre heights and explicit ground, wall and roof surfaces. Supply complete coverage with a margin. The viewer uses surveyed solids instead of generic extrusion wherever a tile has solids. The canopy raster must be EPSG:3857 with heights above ground in metres.

```sh
scripts/heavy -- python3 -B -m scripts.world_tiles prepare --tiles tiles.json \
  --osm region.osm.pbf --lod citygml --canopy canopy.tif --out details
```

Pass `--details details` on workers. For roof colours, garden vegetation and ground appearance supply `--images aerials` containing square north-up zoom-14 `x-y.jpg` tiles up to 4096 px, or zoom-15 `x/y.jpg` tiles at 2048 px each. Tree crowns are estimates from canopy peaks, mapped trunks and green textured patches. Aerial estimates can confuse shrubs and trees. Street widths fall back to lanes and road class. Doors, windows and facade materials are illustrative. Bridges, tunnels, boundaries, joined roads and small courtyards can be inaccurate.

### Optional vision

Start with geometry only. Add `--images aerials --model qwen3-vl:4b-instruct-q4_K_M` to a new run to test the [small vision model](https://ollama.com/library/qwen3-vl) or `--model qwen4:35b-a3b` with a compatible [Qwen4 installation](https://ollama.com/library/qwen4). Install the chosen model on the inference machine first. The model sees one resized aerial per tile containing buildings and returns four constrained landscape classes via [Ollama structured output](https://docs.ollama.com/capabilities/structured-outputs). It influences the local facade palette. Survey geometry and mapped positions take precedence. There is no model-generated code or network action.

The default endpoint is loopback port 11434. Prefer SSH forwarding to a remote model. An explicit `--ollama-host` sends aerials over plain HTTP, so only use it on a trusted network. Use a local-only model. Measure seconds per tile, storage and wall power on the target hardware before scaling. Use `--delay 5` for cooling or `--limit 20` to bound one run. A worker builds one tile at a time.

## Coordinate machines

Seed first. Keep SQLite and its WAL on the coordinator's local disk. Workers need read-only access to the matching data via a mount or an identical local snapshot. The snapshot string is an operator-supplied label. The service compares that label. Verify remote data separately.

1. Supply the same private `ATLAS_TOKEN` through the environment on each machine. Generate a fresh 32-byte random hexadecimal value and keep it out of shell history, logs and Git. Only trusted workers should receive it.
2. On the coordinator run `python3 -B -m scripts.world_tiles serve --db /data/region.db --port 9846`. The server binds to loopback only. On each other machine keep an authenticated `ssh -N -L 9846:127.0.0.1:9846 coordinator` session open.
3. Run one foreground worker per machine. Set `SNAPSHOT` and `CREDIT` to the chosen revision and actual source attribution. Use unique worker names. Add the source flags above as appropriate. For a finite batch omit `--watch`. Reserve continuous work for dedicated machines since it occupies their heavy slot.

```sh
scripts/heavy -- python3 -B -m scripts.world_tiles worker --worker north --port 9846 \
  --source /data/cache --mbtiles /data/region.mbtiles --snapshot "$SNAPSHOT" \
  --credit "$CREDIT" --watch --delay 2
```

A new claim expires after six minutes on the coordinator clock. Keep each job below that time. A crash or lost response can repeat computation. An expired or duplicate submission cannot overwrite an accepted result. Results and completion commit together. Failed jobs retry after a delay and stop after three attempts. `status --db /data/region.db` reports counts by state and worker. Fix missing inputs before `retry --db /data/region.db`. Stop with Ctrl-C and restart against the same database. Seeds and completed results survive restarts.

Each game tile needs a credit of 1–240 UTF-8 bytes. See [source credits](../../MapStudio.md#sources-and-attribution), [survey data](../../RSVESurvey.md#sources-and-attribution) and [Hamburg LoD2-DE](https://suche.transparenz.hamburg.de/dataset/3d-gebaeudemodell-lod2-de-hamburg2). Retain full source and licence information with derived files. The database, viewer, job coordinates and route can expose private locations. No automatic upload, review or publication is part of this tool.
