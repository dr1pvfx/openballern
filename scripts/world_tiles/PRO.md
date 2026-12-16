# Private Atlas PRO tiles

A PRO tile is a native Atlas tile with an optional, versioned survey layer. An installed file in the user's Atlas folder takes precedence over a streamed tile at that address. The stream and original surveys remain intact. This tool runs locally without a vision model. The input list can reveal someone's home and ride history. Keep it, the cache, statistics and all generated files out of the repository.

## Prepare a private build

Use the Atlas Python environment with Pillow, NumPy, Shapely 2, SciPy, mapbox-vector-tile, osmium, pyproj and lxml. Choose a private root and provide these inputs.

* `keys.json` contains distinct zoom 14 pairs, each written as `[x,y]`. Combine a local Strava coverage export with the public catalog footprints. The input mask can include saved courses and camera margins.
* `Original/X-Y.atlas` holds complete native cells. Validate downloads against the server's SHA-256 response and match the coordinates before refining.
* `Source/15-X-Y.pbf` holds the four gzip-compressed Protomaps children of each tile. A second cache can be passed with `--vectors`. The builder reads street classes, bridges, names, street furniture, locality labels and detailed land use. See [planet.py](planet.py) for the archive reader.
* For detailed regional streets and house tags, run the OSM partitioner on a [Geofabrik extract](https://download.geofabrik.de/). The partitioner also accepts OSM XML with referenced nodes. Use a separate output directory per extract under `Surveys/`. Local roads replace the vector network only where their total length reaches 90% of the vector network. Road width is estimated by class when lanes and width are absent.
* For Hamburg, run the LoD2 partitioner on the [April 2026 Hamburg LGV CityGML archive](https://suche.transparenz.hamburg.de/dataset/3d-gebaeudemodell-lod2-de-hamburg2) in EPSG:25832. Each roof match must overlap more than 55% of both footprints. Measured height and rise inform simplified roof planes. Existing full survey solids retain their faces. Run each extraction into fresh directories.

```sh
scripts/heavy -- python3 -m scripts.world_tiles.pro_osm "$ROOT/keys.json" "$EXTRACT" "$ROOT/Surveys/region"
scripts/heavy -- python3 -m scripts.world_tiles.pro_lod "$ROOT/keys.json" "$LOD_ZIP" "$ROOT/LoD2"
scripts/heavy -- python3 -m scripts.world_tiles.pro "$ROOT" --ortho "$HOME/.cache/openballern/rsve-ortho"
```

All photographs are optional. Supply only licensed, north-up Web Mercator imagery with the matching credits in `pro.py`. Each provider receives requests for rectangular areas. The regional image cache uses `Source/X-Y-CODE.jpg` at 1024 pixels and zoom 14, following [the state survey notes](../../RSVEImagery.md) for HH and NI. Other zoom 14 inputs include RP from [Rhineland-Palatinate DOP20](https://lvermgeo.rlp.de/service/aktuelles/detail/vorabinformation/), ZA from [City of Cape Town Aerial Imagery 2024](https://www.arcgis.com/home/item.html?id=739759d8127f4d1f9ba8ef9019878147), FR from [IGN BD ORTHO](https://geoservices.ign.fr/bdortho), ES from [PNOA](https://pnoa.ign.es/pnoa-imagen/visualizadores-y-servicios-web), SH11 or SH12 from Schleswig-Holstein DOP20 at zoom 11 or 12 (4096 or 2048 pixels), US15 from [USGS Imagery Only](https://basemap.nationalmap.gov/arcgis/rest/services/USGSImageryOnly/MapServer), and JP15 from [GSI seamless photos](https://maps.gsi.go.jp/help/use.html) at zoom 15. The optional local orthophoto cache has zoom 15 quadrants and a sources.json manifest. The program screens deep shadow and foliage before estimating median roof colors. Aerial colors cannot establish façade paint. Explicit building tags take precedence over stylistic materials.

## Verify and install

The builder writes atomic `Atlas/X/Y.atlas` outputs, an append-only private `report.jsonl` and, on errors, `failed.json` for retries with `--keys`. Review sparse cells before installing. The PRO flag describes the processing pass. It does not guarantee photographic coverage or a surveyed height for every house.

Validate the complete output in the native game with a local test GPX. The preview fixture expects a route with buildings and trees wholly within the pack. Set `OPENBALLERN_ATLAS_DIRECTORY` to the generated Atlas folder, `OPENBALLERN_ATLAS_GPX` to the GPX and `OPENBALLERN_ATLAS_PREVIEWS` to a new private preview directory. Run `scripts/heavy -- swift test --filter AtlasTests.testPrivateRidePreview`. Back up existing local tiles before atomically installing replacements in `~/Library/Application Support/OpenZwift/Atlas`. Keep independently imported maps, which have higher priority. Free roam retains live junctions and collision geometry. Use Real Life with a GPX and Game scenery for the complete local overlay.

Original attribution stays with each file. OSM and derivative databases are subject to [ODbL](https://www.openstreetmap.org/copyright). Verify all third-party terms before any redistribution. This workflow has no upload step.
