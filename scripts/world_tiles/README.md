# Build an offline world

See [Continuous world mapping](STRATEGY.md) for the proposed multi-site architecture, migration from the fixed pair, update policy and [offline capacity planner](STRATEGY.md#run-the-offline-planner).

A coordinator holds a local SQLite database. Workers claim one zoom-14 tile at a time and send back a compressed scene. The coordinator needs no model or GPU. Workers can run on a single machine, on several machines with the same read-only sources, or alongside a separate Ollama machine. No public tile service is polled.

Choose an output for the completed cells.

* Use **ride** for private, detailed native game scenery. See [Ride a private Atlas](#ride-a-private-atlas).
* The **Game → Normal** JSON is for tools that read the [earlier map format](../../MapStudio.md#earlier-map-tools). It contains terrain, simplified mapped features, building heights and available roof colours. A ride's GPX still controls its gradient.
* Open the **HTML** in a current WebGL 2 browser. It embeds Three.js, the scene and any supplied GPX. The browser builds indexed meshes in 180 m blocks, skips distant blocks and stops drawing while stationary. The viewer includes the survey faces, additional vegetation, aerial texture, individual road widths and model-assisted facade choices. No server, model or internet connection is needed to explore.

## Ride a private Atlas

Run this from the source checkout on your Mac with Python 3.9 or later. Use a private SQLite backup from the spiral worker or the queue coordinator. For example, on Windows use the following from the installation directory to make a consistent backup while mapping continues. Choose a fresh file for each snapshot.

```powershell
.\env\Scripts\python.exe -B -c "import sqlite3; src=sqlite3.connect('file:atlas.db?mode=ro', uri=True); dst=sqlite3.connect('ride.db'); src.backup(dst); dst.close(); src.close()"
```

Transfer the closed backup and the survey credits to the Mac privately. A live database may have uncheckpointed changes in its WAL. Treat the backup as sensitive since it includes the start location. For a large atlas, run the **ride** export next to the worker instead and sync only new `.atlas` files, preserving the numbered subdirectories. Keep live SQLite storage local to the worker.

```sh
scripts/heavy -- python3 -B -m scripts.world_tiles ride --db /private/path/ride.db \
  --credits /private/path/credits --out "$HOME/Library/Application Support/OpenZwift/Atlas"
```

The exporter reads completed results in batches and writes one compressed file per cell. It skips existing files. Use `--replace` for corrected surveys or credits. Include attribution for the local data, including derived tree crowns and imagery, in a UTF-8 text file of up to 2048 bytes. Global spiral sources include their own attribution. The exporter omits worker state, origin and route. The filenames still identify areas. Keep the output outside Git.

Open **Ride setup → Real Life → GPX route** and select an overlapping GPX. Reopen **3D** after adding tiles. Look for **Atlas** on the scenery status. **Game → Auto** and **Normal** show the low-poly scene. **High** uses the Atlas aerial mosaic where available. GPX elevation and road clearance still apply. The game uses the detailed survey buildings and streets when present, otherwise the simplified mapped objects. It draws nearby crowns and street lamps within the normal scenery budgets. Facade materials, windows and vegetation are estimates. Free roam retains its live street and collision layer.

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

## Run a private spiral on Windows

The optional spiral runner is a single-PC alternative to seeding the distributed queue. It needs a connected Windows account with desktop Python (tested with 3.14 and Tk), local Ollama and substantial free space. It downloads [Qwen4](https://ollama.com/library/qwen4:35b-a3b) if missing and keeps the model on the local machine. The first download is about 37 GB. Reserve additional space for the database. The worker stops taking tiles below 80 GiB free on the installation drive and checks again automatically.

1. Make a private installation folder outside Git. Preserve the paths `scripts/map-tiles.py`, `scripts/world_tiles/`, `web/bundle.js` and `web/node_modules/three/LICENSE`. Use the viewer bundle instructions above.
2. In that folder create `source/focus.json` with a two-number JSON array of fractional zoom-14 XYZ coordinates. The first tile contains that point. Optional local surveys take precedence wherever `source/x-y.detailz` exists. Supply matching .map and aerial inputs as above, `source/credits` as UTF-8 text and optionally a single continuous `source/loop.gpx` within the first tile.
3. The worker connects to 127.0.0.1 port 11434. If Ollama listens only on a specific interface, put its local IPv4 address in `source/ollama-ip.txt`. The worker checks that it can bind that address.
4. Create an isolated environment and launch from the private installation directory.

```powershell
python -m venv env
.\env\Scripts\python.exe -m pip install --only-binary=:all: pillow scipy shapely mapbox-vector-tile rasterio requests pmtiles
.\env\Scripts\python.exe -B -m scripts.world_tiles.spiral run
```

Open the controls in a second terminal with `.\env\Scripts\pythonw.exe -B -m scripts.world_tiles.spiral panel`. For automatic startup, the optional [Windows helper](windows.ps1) creates the **Openballern Atlas** desktop shortcut, a current-user Startup shortcut and starts the worker. Use it where local PowerShell scripts are allowed. The worker lock prevents duplicate runs. The panel can close while the worker continues.

* **Pause for gaming** writes a persistent pause flag, cancels the build child and requests that Ollama unload the Qwen4 model. Wait for the paused status. An unconfirmed release means Ollama did not confirm eviction. Other applications sharing this same model may need to reload it. **Resume mapping** retries the interrupted tile. CLI actions are `pause`, `resume` and `status` with the same module. The CLI resume action clears the flag for a running supervisor.
* Click a coloured tile to open its local 3 × 3 neighbourhood in the browser. The panel follows the newest tile until a tile is selected. Choose **Latest** to follow again or **Home** to return to the start. Each selection replaces the local Flight.html snapshot.
* To retire the installation, pause and remove the two shortcuts. Sign out to end the supervisor. Keep the installation and database for later recovery. The SQLite database includes private location data. Use SQLite backup tools for live copies.
* Tiles and the next cursor commit together in atlas.db. Failed input or inference retries with delays up to 15 minutes. A persistent failure holds the spiral at the affected tile so inspect the status. The worker rests 20 seconds after each save. Even with zero processing time this is at most 4,320 tiles per day. All 268,435,456 Web Mercator cells including oceans would take over 170 years at this pace. There is no coverage beyond about 85° latitude. Plan for regional progress, more workers and storage over time.

Global mode makes bounded partial downloads from [Protomaps daily bulk archives](https://docs.protomaps.com/basemaps/downloads), [Mapzen elevation](https://registry.opendata.aws/terrain-tiles/) and [ESA WorldCover Sentinel-2 composites](https://esa-worldcover.org/en/data-access). Providers see network requests for the regions being mapped. No address or saved scene is uploaded. Four zoom-15 children supply each zoom-14 tile. Features can split on edges and dense areas are limited to the game's geometry budget. Each result records its source edition. Editions can differ across days. The satellite composite is 2021 imagery at approximately 10 m resolution. It gives ground colour and context for Qwen where buildings and imagery overlap. It cannot resolve individual roofs or trees reliably. Local survey coverage is much more detailed. Where available, the worker takes local peaks from [Meta and WRI CHMv2 canopy heights](https://registry.opendata.aws/dataforgood-fb-forestsv2/), merges nearby mapped trunks and rejects crowns inside buildings and along paths. Those peaks estimate vegetation positions. A dense stand can represent many more trees than the 5,000 sampled peaks. Where the raster yields no peaks, the viewer uses mapped trees and fills forest polygons procedurally.

## Pair an existing spiral with a Mac

Use this for two machines that may sleep or disconnect independently. The host keeps all finished cells. The Mac takes the remaining route cells in order of track frequency. After those it takes every third spiral index from the cutover. The host skips both those indices and every reserved route cell. Both sides advance independently. A paused computer keeps its assignments. There is no live server or automatic exchange of completed scenery.

### Create the private plan once

1. Install the same current spiral scripts on both computers, each in its own private folder outside Git. Keep the existing host database. Use an empty folder for the Mac with the same script paths, viewer bundle and Python dependencies as above. Install `fitdecode` and `defusedxml` in the environment reading the tracks.
2. Run the following in a checkout, with `ATLAS` pointing to the private Mac folder. Supply a Strava bulk export or individual GPX, FIT and TCX files. Gzip is supported. The reader uses the archive activity index to filter virtual and indoor entries and reads tracks from activities and routes. It ignores other archive folders. Review the counts. A gap over 2 km starts a new segment. The tile list includes a margin for the camera and can reveal locations.

```sh
scripts/heavy -- "$ATLAS/env/bin/python" -B -m scripts.world_tiles.routes \
  --out "$ATLAS/priority.json" /private/export.zip
```

3. Transfer only `priority.json` privately to the host installation root. Pause the host and stop its supervisor, retaining the pause flag. Make a SQLite backup. From that directory run `.\env\Scripts\python.exe -B -m scripts.world_tiles.pair`. This reserves the route cells transactionally and writes `plan.json`.
4. Transfer `plan.json` to the Mac installation root. From that directory run `./env/bin/python -B -m scripts.world_tiles.mac setup`. Compare the printed fingerprints. Restart the host supervisor and resume mapping. Keep both databases and the plan backed up. Never change roles, edit a live plan, downgrade to a solo worker or run a second copy of either database. This is a snapshot of route history. Later activities require a new coordinated assignment.

### Run the Mac

Install llama.cpp with `llama-cli` on PATH. Put both [Qwen4-35B-A3B GGUF](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) UD-IQ2_XXS shards in `models/UD-IQ2_XXS/` and the matching projector at `models/mmproj-F16.gguf`. The worker runs local inference once per cell with buildings and imagery. It releases the model after each call. Check memory pressure on the intended machine.

From a stable checkout, schedule this bounded command with a user LaunchAgent, for example every 90 seconds. Set its working directory to the checkout and ensure the service PATH includes llama-cli. Use the absolute private folder path for ATLAS.

```sh
scripts/heavy -- /bin/sh -c 'cd "$1" && exec ./env/bin/python -B -m scripts.world_tiles.mac tick' atlas "$ATLAS"
```

* From the installation directory use `./env/bin/python -B -m scripts.world_tiles.mac panel` with Tk, or use `status`, `pause` and `resume`. Resume takes effect on the next scheduled run. The Mac skips work on battery or below 80 GiB free. A pause cancels inference and allows outstanding map requests to return.
* The Mac automatically writes local results into the native game Atlas. A failed route build moves behind remaining routes. A persistent failure leaves the route pending. The worker retries on later runs. The next invocation repairs an interrupted game file installation from the committed result.
* For host tiles use the private **ride** import above. Optionally place a closed SQLite host backup at `source/host-snapshot.db` with the matching `source/credits`, `source/focus.json` and optional `source/loop.gpx` for the flight panel. The panel total counts Mac results only.

## Compact Atlas storage

The worker result database and native game export now encode geometry before DEFLATE. Existing scenes and game files still decode. Update the coordinator, workers, flight tools and native client together before writing new files. To serve an older game use `ride --legacy` with a separate output directory. Running `ride --replace` regenerates existing files from a trusted source database. Keep a backup of private results first. Public map JSON is unchanged.

Inside the compressed payload, ATG2 starts with four ASCII magic bytes, a little-endian 32-bit body length, a compact JSON body with tuple markers, then zigzag base-128 deltas predicted independently per marker and component. Marker 1 stores grid heights in centimetres, 2 stores UV at 10⁻⁷ tile precision, 3 stores integer survey XYZ, and 4 stores tree UV plus height and crown width in decimetres. Markers 5–7 compress exact matches on vector and canopy source grids. Values that cannot be represented exactly stay in JSON. Metadata, images, face topology, holes, colors and vertex order are preserved. Readers bound both inflation and reconstruction and validate game tiles as before. The HTML viewer expands scenes at export for compatibility.

## Rank map improvements

Use a private [operator snapshot](../../Server/Maps.md#prioritize-scenery-improvements) or generate a separate, local list from tracks. The local reader counts a tile once per usable track including saved routes. It samples between GPS points without adding the surrounding camera margin. These local counts never go to the server.

```sh
umask 077
scripts/heavy -- python3 -B -m scripts.world_tiles.routes --demand --out /private/visits.json /private/export.zip
python3 -B -m scripts.world_tiles.demand /private/visits.json \
  --atlas "$HOME/Library/Application Support/OpenZwift/Atlas" --out /private/improvements.html
python3 -B -m scripts.world_tiles seed --db /private/enhancements.db \
  --snapshot survey-pass-1 --demand /private/visits.json
```

Open the HTML locally to inspect visit counts, filter missing or installed tiles and export a smaller list for the same seed command. Presence is a filename check on that machine. Other workers may already hold those cells. The dashboard has no network dependencies.

Use a separate coordinator database for a higher-detail pass. Select only cells where better inputs are available. Run with the matching survey sources using the coordinator instructions above. Ranked work precedes ordinary ready jobs and the busiest cells go first. Seeding preserves leases, retry delays and completed work. Use a fresh database and snapshot for a new recipe. This does not change either machine's spiral ownership. Import and review improved tiles before acknowledging operator work.

## Limit detailed scenery to busy areas

Use a finite pass to keep infrequent cells out of the build queue. Start from either your own local tracks or a permitted aggregate demand snapshot. Keep all plans private. A tile list can reveal a rider's location. Do not scrape third-party heatmaps.

```sh
umask 077
scripts/heavy -- python3 -B -m scripts.world_tiles.heat --tracks /private/export.zip \
  --atlas /private/Atlas --min-visits 3 --budget-mib 64 --reserve-kib 320 --out /private/pass1
# With aggregate counts, replace --tracks /private/export.zip with --demand /private/visits.json.
# Skip the seed step when missing.json is empty.
python3 -B -m scripts.world_tiles seed --db /private/pass1/jobs.db \
  --snapshot pass1 --tiles /private/pass1/missing.json
```

* Track mode counts one visit per traversed cell per usable file, including saved routes. It keeps the union of each cell's sampled camera views with a 525 m margin. Aggregate mode ranks **pending** counts in the supplied snapshot. Since positions within a cell are unknown, it includes neighbors around the entire cell. The operator endpoint only returns the top outstanding cells. A missing cell may already be complete.
* To protect a whole course, pass `--pin /private/course.json` with a camera-buffered tile list, for example generated by `scripts.world_tiles.routes` without `--demand`. Pins go first and must fit. Other cells enter in descending visit order if their whole view fits. Overlapping tiles cost space once. A cold neighbor can still be necessary for the view. Coverage counts tile visits, not distinct people, kilometres or uninterrupted routes.
* `active.json` includes the planned [x,y] pairs. `deferred.json` lists remaining candidates. All other cells are implicitly excluded. With `--atlas`, `missing.json` lists work absent from disk and `ready.json` lists the union of complete planned views already on disk and the pin set if fully present. Without a local Atlas, seed with the nonempty active list instead.
* Check `report.json`. The budget covers compact file payloads. Unknown tiles use the chosen reserve, an estimate. Replan against the finished files to measure actual bytes before any distribution. Presence means a nonempty file only. Verify revisions, integrity and distribution rights separately. Keep extra room for indexes, staging and old versions.
* Always start with a fresh job database. Existing queues are additive. Rerun into a new directory when demand or pinned routes change. No files are removed, no running workers are reconfigured and no operator demand is acknowledged. This filter controls a detail build, with streaming and cache eviction still separate work.

### Start a region with open cycling counts

Before enough riders contribute, fill the remaining budget with busy cycling corridors. First run the normal plan for known demand, then give its active list to a separate street-count pass. Omit the pin argument if there is no prior plan.

```sh
umask 077
scripts/heavy -- python3 -B -m scripts.world_tiles.heat \
  --traffic /private/annual.geojson --field anzahl --credits /private/credits.txt \
  --pin /private/pass1/active.json --atlas /private/Atlas \
  --budget-mib 64 --reserve-kib 322 --out /private/extension
```

Use a trusted local GeoJSON FeatureCollection with WGS84 longitude and latitude, LineString or MultiLineString roads and one integer count per feature. Use one period from one source and region per pass. Check that the download is complete and has no overlapping copies of the same observations. The file is loaded into memory, so split large datasets by region. Supply source name, edition, attribution, license and modifications in the credits file. This text stays in the private report.

For example, [Hamburg DB Rad+](https://suche.transparenz.hamburg.de/dataset/radverkehrsmengen-db-rad-hamburg10) provides annual counts through its [WFS](https://geodienste.hamburg.de/HH_WFS_DB_Rad_Plus?SERVICE=WFS&REQUEST=GetCapabilities). Request one full year such as `de.hh.up:jahr2025` as GeoJSON in EPSG:4326, then use `anzahl`. Credit Freie und Hansestadt Hamburg, Behörde für Verkehr und Mobilitätswende ([DL-DE BY 2.0](https://www.govdata.de/dl-de/by-2-0)) and © OpenStreetMap-Mitwirkende ([ODbL](https://www.openstreetmap.org/copyright)). The source covers consenting app users and suppresses low counts. Treat missing streets as unknown.

The planner splits road edges at tile boundaries and weights each piece by approximate ground length times recorded trips. This avoids favoring roads split into many short records. It ranks complete camera neighborhoods by estimated rider-km (minimum 1, adjustable with `--min-rider-km`). A city commute may be a weak predictor of game interest. Keep actual game demand first and never feed public scores into visit counts or acknowledgments.

Compare `pinned_rider_km` and `covered_rider_km` in the report to see how much of this dataset the extension adds. Seed **only a nonempty additional.json** for supplemental work. It excludes pins and existing files. The full active list includes pins. Replan from the current real-demand list for each refresh so yesterday's estimate can give way to new rides. No workers or hosted tiles change automatically.

## Build an offline ride atlas

Create an interactive world index with profiles, downloadable GPX files, native compact scenery and a flyable viewer per course. This is a local data build. It never writes to the game, claims live jobs or contacts a tile server. Use the geodata environment above with `defusedxml` installed. Rebuild the viewer bundle from this revision as described under **Try a bundled tile**.

Prepare a private input directory with `Credits.txt`, a `Routes` folder and `courses.json`. Each catalog key names a GPX file without its extension. The values give country, filter category and the short description. For example, this entry reads `Routes/Pass climb.gpx`.

```json
{"Pass climb": ["France", "Climbs", "West approach"]}
```

Use one continuous track segment with elevations in metres per course. The builder includes a 525 m camera margin and deduplicates common cells. Split tracks with gaps above 2 km, antimeridian crossings or corridors larger than 128 cells. Route data is included in the output, so remove private positions and metadata first.

* Supply a local source directory with gzipped Protomaps vector tiles named `15-x-y.pbf`, plus zoom-12 Terrarium files named `x-y.png`. Include all four vector children of each zoom-14 cell and every DEM neighbor returned by `terrain_keys`. Use a consistent edition of each source and put attribution, license, derivation and edition in the credits.
* Optionally add `x-y.crowns` per zoom-14 cell, JSON tuples of normalized u, v, height and width in metres from `planet.crowns` on the Meta/WRI canopy product. These files carry that product's attribution in the native export. Peaks inside mapped roads or buildings are filtered. Without canopy, the viewer uses mapped trees and estimates forest fill.
* The 3D viewer embeds compressed scenery. It keeps at most a 3 × 3 neighborhood decoded as the rider moves or seeks, releasing GPU resources when a tile leaves. Each course is independently usable offline. The native Atlas stores shared tiles once. Terrain, vegetation, crossings and building heights are approximate. These virtual tracks do not indicate real-world cycling access.

```sh
scripts/heavy -- python3 -B -m scripts.world_tiles.hotspots \
  --pack /private/courses --source /private/tiles \
  --bundle .build/atlas/web/bundle.js --out /private/rides
```

Open `Atlas.html` in a WebGL 2 browser. Keep the output folders together. Use **Explore in 3D** to fly and **Ride** to follow a course, or import a GPX in Real Life. The Atlas folder requires a game build with ATG2 support. Use `tiles.json` as a pin set in a heat plan. Check its overlap against running jobs before assigning any additional work.

### Show nearby courses together

When several courses start near one another, add an optional `regions.json` next to `courses.json`. Each region adds a map button and limits the course list and category filter to its rides. The first course in the list is selected on entry. You can also open a region directly with a URL fragment such as `Atlas.html#Peninsula`.

```json
[
  {
    "name": "Peninsula",
    "courses": ["Pass climb"],
    "land": [[[5.8, 44.9], [6.2, 44.9], [6.2, 45.3], [5.8, 45.3]]],
    "places": [[6.0, 45.1, "Village", "left"]]
  }
]
```

Replace the example rectangle with a simplified local coastline or land outline. Each ring contains longitude and latitude pairs. Include attribution in the pack credits. Optional place labels use longitude, latitude, text and label side (`left` or `right`). The view automatically fits the listed courses. All views share the same GPX files, viewers and native tiles.

## Return all work to the Windows host

Pause both paired workers, disable the helper's scheduled launch and stop both supervisors. Make a SQLite backup of the retired helper. While the host is paused, run the following from the host installation with a private JSON array of extra priority `[x,y]` pairs (use `[]` for none).

```powershell
.\env\Scripts\python.exe -B -m scripts.world_tiles.solo helper.db priority.json
```

The migration holds the worker lock, saves a host backup, checks that the pairing matches and imports the helper in one transaction. It keeps existing results, the remaining route list and the old pairing fingerprint. Extra priority cells run first. The cursor replays from the split to fill gaps, skipping completed addresses. Keep the helper retired even after a reboot. Restore the host backup together with its original code if rolling back. Never run the old split scheduler on a reunited database.

The reunited Windows worker waits for 90 seconds without input. Activity cancels in-flight builds and asks Ollama to unload the model. The gaming pause persists independently and also suspends new uploads. Two builder processes share one supervisor. Results commit in cursor order with a two-second break between batches. Run only on hardware and network connections suitable for sustained mapping. The desktop panel shows the combined result count.

### Optional automatic delivery

Read the [archive disclosure and setup](../../Server/Maps.md#operator-atlas-archive) first. The public map will reveal every completed tile location, including the backlog. No original ride files are sent. In the private installation only, place local survey attribution in `source/ride-credits.txt` and create an owner-only `writer.json` containing a bare HTTPS `origin` and the separate `token`. Do not add these files to the repository. Restart the supervisor. Omitting the writer file leaves automatic delivery off.

An SQLite trigger queues each insert in the tile transaction. The first run also queues the existing database. New builds take precedence over backlog. An acknowledgment must match both coordinates and the SHA-256 of the native compressed cell. Failed requests stay in the outbox with backoff. Check the panel or run `SELECT error,count(*) FROM outbox GROUP BY error` locally. Keep a single writer per archive. If the destination changes, reconcile the archive and queued records before changing its stored origin.

### Automatic route priority

A solo mapper with delivery configured polls the archive every 30 seconds. A validated window of up to 512 missing tiles replaces the local SQLite `atlas_jobs` queue atomically. The server prioritizes Companion mapping requests, then featured rides. The supervisor uses the existing two lanes, skips local results and removes overlaps with local reservations at commit. Once the remote window is exhausted it continues local routes, then the spiral. Failures defer a tile for 15 minutes. A failed poll retains the last window and retries in two minutes. Manual pause suspends polling and delivery. Interactive use continues to suspend generation until 90 seconds of idle time.

Run **one** solo supervisor per archive. This is a pull queue for a dedicated mapper, without distributed leases. Keep its database and writer configuration private. The server receives completed tiles through the existing outbox. The public Atlas shows completed addresses and the operator catalog, while pending rider locations stay off the public map.
