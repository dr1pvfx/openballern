# Route maps and weather

Open **Real world → Routes**. Choose an **Atlas classic**, an **RSVE** club route or a **Saved** track. **Use own GPX** opens a file from your device. You can also drop a GPX onto the route browser.

The app requests the public Atlas catalog anonymously when you open Routes. Selecting an online classic downloads the route geometry to this device. The Hamburg loop, all five RSVE routes and your saved tracks remain available offline.

Choose **Map** to see the full course or **3D** to inspect the road. Switch **Reverse** on to ride the other way or off to restore the original direction. The map shows **Start** and **Finish** on one-way routes. Loops and out-and-back rides share a **Start / Finish** marker. A gold marker shows where to turn around. The menu beside the climb total lets you change the return leg or remove a local track. The GPX controls the grade and finish. Choose **Use route** to return to setup.

## Do I need to download the map?

| Map status | What happens when you ride |
| --- | --- |
| Included offline | The app already has the streets and terrain. |
| Stream missing areas | Previewing in 3D or riding loads missing areas as you go. Turn this off to use only local data. Where coverage ends you can still follow the GPX road. |
| Preloaded | The whole route is available without streaming. |

The 3D preview, setup and ride show **Atlas** or **Atlas PRO** when the current area uses generated scenery. **Live Atlas** means the game loaded it from the server. Your own imported edits take priority. Next come installed Atlas maps, saved Atlas downloads from the selected server, then streamed maps if enabled. A basic street download stays available as a fallback. Ride type and route direction do not change this order.

**Preload route → Download map** saves the route in both directions. The app checks included and saved areas, then requests missing Atlas tiles. For gaps it fetches streets from OpenFreeMap and terrain from Mapzen on AWS. Requests use area numbers that can reveal where you ride. Importing the GPX itself stays local.

The progress bar shows how much is saved. You can stop and resume. Each batch allows up to 3,000 requests or 50 MB. Select **Resume preload** for another batch. Once complete, choose **Preview in 3D** or **Done**.

A complete preload can include basic streets for areas that had no Atlas coverage at the time. **Manage download → Check Atlas** looks for newer coverage there and saves it for both directions. The server receives area numbers. You can keep riding offline if an area still has no match. Maps installed on this device are picked up automatically without checking the server.

**Manage download → Remove download** clears downloaded tiles for the area across local profiles and overlapping routes. It keeps included maps and GPX files. Deleting a GPX alone leaves map data installed. Downloads live in `~/Library/Application Support/OpenZwift/OfflineMaps` on Mac. Atlas tiles are specific to their game server.

## Choose the conditions

For a real-world route or free roam, set **Weather** below **Location** in ride setup. The same selector is available in **Advanced options**.

- **Off** starts with calm air and dry roads.
- **Live** requests current weather from Open-Meteo using your approximate virtual position. This works even with a preloaded map.
- **Manual** lets you set the direction the wind blows from, speed in km/h, rainfall in mm/h and a fixed hour of day. Set rain to zero for a dry road. Click the weather summary to change it again.

Free roam needs online maps because you steer beyond a fixed route. Weather remains a separate choice.

### Optional detailed vegetation for a personal GPX

The fallback download uses public vector tile layers. These often contain woodland and park boundaries but omit individual trees. For the same level of detail as the included courses, you can process a regional OpenStreetMap `.osm.pbf` extract locally. Preload the route to get the base scenery first. From the source checkout, install the [vegetation builder dependencies](Resources/Vegetation/README.md#rebuilding) and supply your regional extract and GPX paths.

```sh
scripts/heavy -- .build/veg-env/bin/python scripts/map-vegetation.py region.osm.pbf \
    --tracks route.gpx --output "$HOME/Library/Application Support/OpenZwift/Vegetation"
```

The builder reads both files locally. The output covers whole map tiles, so choose an extract covering the course and surrounding area. Rerunning the command replaces matching local files. Reopen **3D** to see the result. These files take priority over bundled vegetation and stay separate from shareable maps. To restore the original layer, remove the corresponding `.veg` files from that directory.

## Build a region on several machines

The [offline world builder](scripts/world_tiles/README.md) queues zoom-14 tiles from a GPX, tile list or local vector archive. Workers can add aerial colours, surveyed building shapes, tree crowns and optional local Qwen material estimates. Use [Ride a private Atlas](scripts/world_tiles/README.md#ride-a-private-atlas) to install completed cells in `~/Library/Application Support/OpenZwift/Atlas`. Repeating the export adds new areas. The app reads private Atlas cells automatically. Open **3D** to preview them. Use the info button beneath the minimap for credits.

## Included courses

Five [RSVE courses](Resources/RSVE/Tracks/README.md) represent six archived rides. The Norden Hausrunde plan was used twice. The short Nikolausfahrt course covers the recorded section. [Hamburg’s Außenalster loop](Resources/Hamburg.gpx) adds an 8.32 km city ride. All six courses share 249 regional tiles. The zoom-14 Web Mercator tiles supply elevation and map geometry. A separate [vegetation and street detail layer](Resources/Vegetation/README.md) adds local detail. The included courses work offline.

OpenStreetMap tree points, tree rows and hedges give individual streets their shape. The renderer uses recorded height, crown diameter and leaf type where available. It fills gaps in woodland and orchards with generated trees, keeps trunks clear of the course and limits detail at a distance. Benches, bus stops and bike parking use mapped locations. See the [extraction notes](Resources/Vegetation/README.md) to rebuild this layer.

The [RSVE survey layer](RSVESurvey.md) adds roof colours sampled from aerial photographs, building heights, roof shapes and tree crowns along these courses.

The sample was precomputed with the included builder. It clips and simplifies mapped features, prioritizes roads in dense areas and samples relief along shared edges. Aerial detail, road widths, terrain and building heights are approximate. GPX elevations on the road can differ from the surrounding terrain.

The Hamburg sample uses a consistent elevation on both passes through the short turnaround near kilometre six. This correction changes the route fingerprint. For multiplayer, select the same bundled course on each Mac. An older copy saved under **Saved** still uses its original profile.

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
