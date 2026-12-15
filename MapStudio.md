# Premade maps, offline GPX routes and AI map looks

Open **Ride setup → Real Life → GPX route**. Select a course under **Premade** for immediate offline riding, or drop in a GPX and select it under **My GPX**. Choose a map look and click **Use route**.

| Look | What you ride |
| --- | --- |
| Game → Auto | Local or approved game maps. Normal takes priority when the same source offers both quality levels. |
| Game → Normal | Low-poly buildings, roads, water and vegetation on surveyed terrain. |
| Game → High | Satellite imagery mapped onto the game terrain and rooftops. This also opens earlier satellite tiles stored with the version 1 style value `realistic`. |
| Realistic | Local 3D surveys with photographs mapped to their actual triangles, including building façades. Requires a separate survey pack. |

Choose **3D** beside the route name and move the preview slider to inspect local scenery anywhere along the course. Switch between **Aerial** and **Road** to check the landscape and street view. Both previews stay offline. Select **Route** for the full course map.

All map looks use the game's Metal renderer. The original GPX controls the course, gradient and finish even where the scenery disagrees.

## Ride a local 3D survey

1. Choose **Realistic → Local 3D maps**. The first time you choose Realistic on a route with no installed survey, the import window opens automatically.
2. Use **Import 3D map** to select a folder with `manifest.json`, numbered meshes and JPEG texture atlases. If you need a survey, **Copy prompt** gives a local assistant the map area and format. **Save builder** also exports the [Hamburg survey converter](Photogrammetry.md) and area numbers. The converter downloads parts of the city’s aerial survey when you run it. Other regions need a suitable licensed data source.
3. Choose **Preview Realistic** to jump to the first covered part of the course. Use the slider to check the rest, then choose **Use route**. A ride starts at the usual GPX start. In coverage gaps the game uses available offline scenery or the GPX road. The GPX lane stays smooth even where trees, parked cars or elevation differences intrude in the scan. Aerial scans can look soft or distorted at street level.
4. During a ride, choose **Aerial view** beneath the minimap to follow the rider from above. **Back to road** returns to the previous camera. Changing cameras or leaving the survey also ends the aerial view.
5. To reclaim space, use the trash button in **Local 3D maps**. Removing a local copy affects all overlapping routes and profiles on this Mac and preserves the source folder.

Scans are stored in `~/Library/Application Support/OpenZwift/PhotoMaps` and never enter community map requests or submissions. The app reads nearby survey tiles as you move. Neither an account nor a running model is needed to ride. The prompt and builder contain nearby tile numbers that reveal the area. Live weather and online rider sharing have separate controls.

## Download a low-poly map

1. Select an imported course under **My GPX**, then open **Download map**. Review the coverage and click **Download map** in the sheet to start. If the route is entirely inside a premade area, **Included map** takes you straight to the offline options. OpenFreeMap and Mapzen terrain on AWS receive only the tile numbers for missing areas. Those numbers can reveal the course location. The GPX file stays local. No account, AI model or live weather is required.
2. Stop and resume as needed. Each explicit download requests up to 3,000 items or 50 MB, whichever comes first, within [OpenFreeMap’s offline limits](https://openfreemap.org/tos/). Saved tiles survive interruptions and work in either direction. Choose **Preview in 3D** to check the result.
3. Use **Game → Auto** or **Game → Normal** and ride with live data off. The download supplies terrain, streets, water, buildings and land cover. The game infers foliage and crop patterns from the available features. Exact tree positions and dimensions depend on local data. Downloading scenery leaves the GPX elevation profile unchanged.

Downloaded tiles live in `~/Library/Application Support/OpenZwift/OfflineMaps`. They are shared across overlapping routes and local profiles. **Remove download** deletes the tiles for the area and keeps GPX routes, premade maps and custom AI imports. Deleting a GPX alone leaves map data installed.

### Optional detailed vegetation for a personal GPX

The regular download uses the public vector tile layers. These often contain woodland and park boundaries but omit individual trees. For the same level of detail as the premade courses, you can process a regional OpenStreetMap `.osm.pbf` extract locally. Use **Download map** to get the base scenery first. From the source checkout, install the [vegetation builder dependencies](Resources/Vegetation/README.md#rebuilding) and supply your regional extract and GPX paths.

```sh
scripts/heavy -- .build/veg-env/bin/python scripts/map-vegetation.py region.osm.pbf \
    --tracks route.gpx --output "$HOME/Library/Application Support/OpenZwift/Vegetation"
```

The builder reads both files locally. The output covers whole map tiles, so choose an extract covering the course and surrounding area. Rerunning the command replaces matching local files. Reopen **3D** to see the result. These files take priority over bundled vegetation and stay separate from shareable maps. To restore the original layer, remove the corresponding `.veg` files from that directory.

## Build a region on several machines

The [offline world builder](scripts/world_tiles/README.md) queues zoom-14 tiles from a GPX, tile list or local vector archive. Workers can add aerial colours, surveyed building shapes, tree crowns and optional local Qwen material estimates. Use [Ride a private Atlas](scripts/world_tiles/README.md#ride-a-private-atlas) to install completed cells in `~/Library/Application Support/OpenZwift/Atlas`. Repeating the export adds new areas. Choose **Game → Auto** or **Normal** to use the local survey on any overlapping GPX, or **High** for aerial colours where available. Open **3D** for an offline preview. The app reads nearby cells as you ride. Removing this folder restores the usual fallback scenery. Atlas files are separate from shareable imports.

The builder can also export **Game → Normal** JSON for manual import or a standalone HTML neighbourhood to fly around and follow a GPX at eye height.

## Generate with your own assistant

1. Choose **Game → AI generate map look**, select a style and click **Copy prompt**. Paste it into a local AI assistant that can retrieve geodata and run code to create files. The app makes no model calls. The prompt contains the nearby map tile numbers, which reveal the general area. It excludes the rider, route name, point sequence and activity file.
2. If your assistant can open folders, **Save builder** gives it a head start. Ask it to follow the saved `prompt.txt`. The new folder contains the prompt, `tiles.json` with the area numbers and a Python builder for both game quality levels. The builder can download map and terrain data by tile number. High also needs a folder of georeferenced JPEGs from your assistant. Ask it to verify coverage and attribution. Use only material you can redistribute. The [tile format](Server/Maps.md#version-1-tile) describes a complete geographic area.
3. Choose **Import tiles** and select the JSON files for this route and look. Import up to 128 files at a time, with a 2 MiB limit per tile and 64 MiB total per batch. A tile that fails validation prevents installation of the batch. Importing the same region and style replaces its local version. You can import partial coverage.
4. Choose **Use Game · High** or **Use Game · Normal**, then **Use route**. The map applies to other routes through those areas too. Switch back to **Auto** at any time.

Local imports live in `~/Library/Application Support/OpenZwift/MapTiles` and work offline for every profile on this Mac. **Local tiles** shows imported files for the current route and style. Select areas to remove them or share them. Deleting a GPX leaves reusable scenery installed.

## Community maps

In Game mode, GPX rides check custom imports first, then private Atlas tiles, approved community maps when live scenery is enabled, then premade maps, downloaded scenery and finally live tiles if enabled. A missing area falls back to the GPX road. Free roam uses improved terrain and imagery with live streets, buildings and collision boundaries. Map credits are available through the info button beneath the minimap.

Live map lookups send nearby zoom-14 tile numbers to the game server without account credentials. Sequences of requests can identify the approximate route. The client keeps recent responses in memory for up to five minutes. It never submits imports automatically.

Sign in to a member account under **Online** to contribute. Select your imported tiles under **Local tiles → Share for review** and check the destination. Confirm only if the geometry, source credit and any imagery are suitable for public redistribution and contain no private information. The submission includes the selected geographic tiles and uses your signed-in account. It excludes the GPX, local filename and ride activity. The operator reviews each proposal against the currently approved version with their own model. Only an approved proposal replaces the public map. The [operator guide](Server/Maps.md) covers review credentials, local model setup and publication.

## Premade courses

Five [RSVE courses](Resources/RSVE/Tracks/README.md) represent six archived rides. The Norden Hausrunde plan was used twice. The short Nikolausfahrt course covers the recorded section. [Hamburg’s Außenalster loop](Resources/Hamburg.gpx) adds an 8.32 km city ride. All six courses share 249 regional tiles. Each zoom-14 Web Mercator tile has a raw DEFLATE-compressed `.map`, a satellite `.jpg` for Game → High and a [vegetation and street detail file](Resources/Vegetation/README.md). Both game quality levels work offline and share elevation and geometry.

OpenStreetMap tree points, tree rows and hedges give individual streets their shape. The renderer uses recorded height, crown diameter and leaf type where available. It fills gaps in woodland and orchards with generated trees, keeps trunks clear of the course and limits detail at a distance. Benches, bus stops and bike parking use mapped locations. See the [extraction notes](Resources/Vegetation/README.md) to rebuild this layer.

The [RSVE survey layer](RSVESurvey.md) adds roof colours sampled from aerial photographs, building heights, roof shapes and tree crowns to both Game settings along these courses. The same guide explains how to build a single local Realistic pack covering all five courses, including the stretches beyond Hamburg’s 3D scan.

The sample was precomputed with the included builder. It clips and simplifies mapped features, prioritizes roads in dense areas and samples relief along shared edges. Aerial detail, road widths, terrain and building heights are approximate. GPX elevations on the road can differ from the surrounding terrain. The 10 m satellite mosaic shows ground cover and roof colors. Street-level photography and individual façade textures are outside this dataset.

The Hamburg sample uses a consistent elevation on both passes through the short turnaround near kilometre six. This correction changes the route fingerprint. For multiplayer, select the same premade course on each Mac. An older copy saved under **My GPX** still uses its original profile.

### Sources and attribution

* [OpenFreeMap](https://openfreemap.org/), © [OpenMapTiles](https://openmaptiles.org/), © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). The extracted and simplified vector database is available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/). The vector tile snapshot used here is `20261122_124456_pt`.
* [Mapzen terrain](https://registry.opendata.aws/terrain-tiles/) accessed 13 December 2026. Europe terrain data produced using Copernicus data and information funded by the European Union - EU-DEM layers. See [terrain attribution](https://github.com/tilezen/joerd/blob/master/docs/attribution.md).
* Satellite mosaic from the [German Federal Agency for Cartography and Geodesy](https://gdz.bkg.bund.de/index.php/default/wms-deutschlandmosaik-aus-sentinel-2-daten-wms-sentinel2-de.html). Europäische Union, enthält veränderte Copernicus Sentinel-Daten (2024). The RGB mosaic is reprojected to Web Mercator, sampled at 256 pixels per tile and mapped to the 3D surface. See the [Sentinel data notice](https://sgx.geodatenzentrum.de/web_public/gdz/lizenz/deu/sentinel_data_legal_notice_deu.pdf).

### Rebuild the sample

Use Python 3.9 or later with Requests, Pillow, Shapely 2 and mapbox-vector-tile 2 in a local environment. The first command requests public data by tile number or bounding box. If the offline download limit is reached, run the first command again to resume. The second builds the pack locally. The builder keeps the source snapshot and cache under `.build/map-cache`. Rebuilding with newer data can change the scenery.

```sh
scripts/heavy -- python3 scripts/map-tiles.py Resources/Hamburg.gpx Resources/RSVE/Tracks/*.gpx --download --satellite Resources/RSVE/Maps
scripts/heavy -- python3 scripts/map-tiles.py Resources/Hamburg.gpx Resources/RSVE/Tracks/*.gpx --output Resources/RSVE/Maps --pack
scripts/heavy -- swift test --filter 'MapStudioTests|OfflineSceneryTests'
```

Omit `--pack` and use a separate output directory to inspect uncompressed game tile JSON. The German satellite source and EU terrain attribution are specific to these courses.
