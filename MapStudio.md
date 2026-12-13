# AI map looks and RSVE rides

Open **Ride setup → Real Life → GPX route**. Select a route under **Premade · RSVE**, drop in a GPX or choose **Import GPX**. With **Game** graphics, choose a map look and click **Use route**.

| Look | What you ride |
| --- | --- |
| Auto | Available local or approved maps. Game look takes priority when the same source offers both styles. |
| Game look | Low-poly buildings, roads, water and vegetation on surveyed terrain. |
| Realistic | Georeferenced aerial or satellite imagery draped over terrain and rooftops. The rider, buildings, streets and trees are 3D models. |

Choose **3D** beside the route name and move the preview slider to inspect local scenery anywhere along the course. Switch between **Aerial** and **Road** to check the landscape and street view. Both previews stay offline. Select **Route** for the full course map.

**Real** still streams Apple Maps. AI map looks use the game's Metal renderer. Neither changing the look nor sharing a map changes your course, gradient, finish or trainer settings. The ride follows the original GPX even where scenery and route data disagree.

## Generate with your own assistant

1. Choose **AI generate map look**, select a style and click **Copy prompt**. Paste it into a local AI assistant that can retrieve geodata and run code to create files. The app makes no model calls. The prompt contains the nearby map tile numbers, which reveal the general area. It excludes the rider, route name, point sequence and activity file.
2. If your assistant can open folders, **Save builder** gives it a head start. Ask it to follow the saved `prompt.txt`. The new folder contains the prompt, `tiles.json` with the area numbers and a Python builder for both looks. The builder can download map and terrain data by tile number. Realistic also needs a folder of georeferenced JPEGs from your assistant. Ask it to verify coverage and attribution. Use only material you can redistribute. The [tile format](Server/Maps.md#version-1-tile) describes a complete geographic area.
3. Choose **Import tiles** and select the JSON files for this route and look. Import up to 128 files at a time, with a 2 MiB limit per tile and 64 MiB total per batch. A tile that fails validation prevents installation of the batch. Importing the same region and style replaces its local version. You can import partial coverage.
4. Choose **Use Realistic** or **Use Game look**, then **Use route**. The map applies to other routes through those areas too. Switch back to **Auto** at any time.

Local imports live in `~/Library/Application Support/OpenZwift/MapTiles` and work offline for every profile on this Mac. **Local tiles** shows imported files for the current route and style. Select areas to remove them or share them. Deleting a GPX leaves reusable scenery installed.

## Community maps

The app checks your local tiles first. **Live scenery & weather** also checks for approved tiles by region and style, then falls back to bundled maps and live scenery. With live data off it uses local and bundled tiles only, falling back to the GPX road. Free roam uses improved terrain and imagery with live streets, buildings and collision boundaries. Map credits are available through the info button beneath the minimap.

Live map lookups send nearby zoom-14 tile numbers to the game server without account credentials. Sequences of requests can identify the approximate route. The client keeps recent responses in memory for up to five minutes. It never submits imports automatically.

Sign in to a member account under **Online** to contribute. Select your imported tiles under **Local tiles → Share for review** and check the destination. Confirm only if the geometry, source credit and any imagery are suitable for public redistribution and contain no private information. The submission includes the selected geographic tiles and uses your signed-in account. It excludes the GPX, local filename and ride activity. The operator reviews each proposal against the currently approved version with their own model. Only an approved proposal replaces the public map. The [operator guide](Server/Maps.md) covers review credentials, local model setup and publication.

## The RSVE sample

Five [premade courses](Resources/RSVE/Tracks/README.md) represent six archived rides. The Norden Hausrunde plan was used twice. The short Nikolausfahrt course covers the recorded section. The 241 regional tiles are shared across rides. Each pair of files uses the same zoom-14 Web Mercator x and y. A `.map` holds a raw DEFLATE-compressed game tile. Its companion `.jpg` supplies the satellite image for Realistic. The two styles share the same elevation grid and map objects. Both work offline.

The sample was precomputed with the included builder. It clips and simplifies mapped features, prioritizes roads in dense areas and samples relief along shared edges. Aerial detail, road widths, terrain and building heights are approximate. GPX elevations on the road can differ from the surrounding terrain. The 10 m satellite mosaic shows ground cover and roof colors. Street-level photography and individual façade textures are outside this dataset.

### Sources and attribution

* [OpenFreeMap](https://openfreemap.org/), © [OpenMapTiles](https://openmaptiles.org/), © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). The extracted and simplified vector database is available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/). The vector tile snapshot used here is `20261122_124456_pt`.
* [Mapzen terrain](https://registry.opendata.aws/terrain-tiles/) accessed 13 December 2026. Europe terrain data produced using Copernicus data and information funded by the European Union - EU-DEM layers. See [terrain attribution](https://github.com/tilezen/joerd/blob/master/docs/attribution.md).
* Satellite mosaic from the [German Federal Agency for Cartography and Geodesy](https://gdz.bkg.bund.de/index.php/default/wms-deutschlandmosaik-aus-sentinel-2-daten-wms-sentinel2-de.html). Europäische Union, enthält veränderte Copernicus Sentinel-Daten (2024). The RGB mosaic is reprojected to Web Mercator, sampled at 256 pixels per tile and mapped to the 3D surface. See the [Sentinel data notice](https://sgx.geodatenzentrum.de/web_public/gdz/lizenz/deu/sentinel_data_legal_notice_deu.pdf).

### Rebuild the sample

Use Python 3.9 or later with Requests, Pillow, Shapely 2 and mapbox-vector-tile 2 in a local environment. The first command requests public data by tile number or bounding box. The second builds the pack locally. The builder keeps the source snapshot and cache under `.build/map-cache`. Rebuilding with newer data can change the scenery.

```sh
python3 scripts/map-tiles.py Resources/RSVE/Tracks/*.gpx --download --satellite Resources/RSVE/Maps
scripts/heavy -- python3 scripts/map-tiles.py Resources/RSVE/Tracks/*.gpx --output Resources/RSVE/Maps --pack
scripts/heavy -- swift test --filter MapStudioTests
```

Omit `--pack` and use a separate output directory to inspect uncompressed game tile JSON. The German satellite source and EU terrain attribution are specific to these courses.
