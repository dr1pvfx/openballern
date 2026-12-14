# RSVE scenery

Choose a [premade course](Resources/RSVE/Tracks/README.md) under **Real Life**. All five courses share the same landscape on overlapping roads. Reversing a ride uses the same scenery.

* **Game → Normal** uses low-poly houses and trees. **Game → High** adds satellite textures. Both use a small offline layer with roof colours, building heights, roof shapes and tree crowns where the surveys support them.
* **Realistic** uses a separate local photo pack. To install on a new Mac, choose **Realistic → Local 3D maps → Import 3D map** and select the finished folder containing `manifest.json`. The app checks and copies the pack into its local library. Import it once for all five courses. The pack, photo cache and raw survey data stay off the community map service.

## What to expect

Hamburg's 2022 aerial survey includes textured walls, roofs, bridges and vegetation. [The survey](Photogrammetry.md) covers the Nikolausfahrt and Deichrundfahrt and parts of the three northern rides. Expect blurred surfaces, fused trees and occasional gaps under bridges. Aerial view shows the most detail.

Outside the scan, the builder projects orthophotos onto terrain and adds the individual roof facets and walls available in Schleswig-Holstein's building models. A margin around each image supplies roof pixels across tile boundaries. The vertical walls use stock brick and plaster patterns because a vertical aerial photo cannot show a facade. Trees have separate trunks and crowns, with leaf colours sampled from nearby aerial pixels. Where building data is absent the photo stays on the terrain. A low layer of aerial imagery fills surveyed gaps along the GPX line. Lighting and seasons can change at survey boundaries. GPX positions and gradients stay unchanged.

The 14 December 2026 build produced a 2.73 GiB local pack. The 5,007 tiles include 1,993 from Hamburg, 3,005 regional tiles with 30,764 building solids and 38,917 modelled trees, and nine small underlays for ten partially surveyed cells. All 58,793 GPX samples intersected a surface in the combined pack.

| Course | Samples in Hamburg scan cells | Samples beyond the scan | Total checked |
| --- | ---: | ---: | ---: |
| Nikolausfahrt | 1,269 | 0 | 1,269 |
| Norden Hausrunde | 896 | 10,768 | 11,664 |
| Deichrundfahrt | 12,071 | 0 | 12,071 |
| Sonntagsrunde · 50 km | 820 | 10,536 | 11,356 |
| Sonntagsrunde · 100 km | 6,880 | 15,553 | 22,433 |

The Hamburg column includes partial cells. Sampling restarts at each segment, so these counts describe the validation points and only approximate the distance covered.

## Game measurements

The 196 bundled files contain 34,977 roof records and 62,226 estimated tree crowns. They add 34,679 roof colours and 26,657 height values. Of the heights, 12,896 come from matched state models and 13,761 from the Hamburg mesh. Counts refer to records in the corridor, including clipped footprints at tile edges.

The [builder](scripts/rsve-survey.py) matches existing Game footprints to nearby state building polygons by intersection over union, requiring a score above 0.42. It takes the highest roof vertex, the difference between ridge and eaves and a simplified [roof type](https://lgln-geodaten.niedersachsen.de/download/129183/Produkt-_und_Formatbeschreibung_LoD2.pdf). Where only the Hamburg mesh is present it compares the roof interior to lower surfaces in the surrounding area. Flat and pitched roofs inferred that way are approximate. The median aerial colour inside each outline excludes much of the surrounding foliage and deep shadow. The current game geometry determines ridge orientation. Unmatched houses keep their usual appearance for each field without a measurement.

Tree locations come from local peaks over 3.5 m in a smoothed canopy model. Crown widths use nearby canopy coverage. These are estimates, especially along hedges and continuous woodland. Existing mapped trunks take priority. The builder excludes crowns inside mapped buildings, and the renderer keeps the lane clear and limits the number of nearby trees.

Each `Vegetation/x-y.detail` is a raw DEFLATE stream containing a UTF-8 JSON object at XYZ zoom 14. Version 1 has `version`, `x`, `y`, `credit`, `roofs` and `trees`. Positions are fractions of a tile measured from the north-west, increasing east and south. Distances are in metres.

* Each roof stores the zero-based object index in the bundled map, bounding-box midpoint u and v, shape, height above ground, rise and packed RGB colour. Shapes are unknown (−1), flat (0), gabled (1), hipped (2) or pyramidal (3). Zero height and −1 colour retain the usual values. The renderer checks the midpoint before using the index.
* Each tree stores u, v, height and diameter. A local file under `~/Library/Application Support/OpenZwift/SurveyDetails/` can override a bundled tile. These files are read separately from shareable tiles.

## Rebuild on macOS

Use a fresh workspace for intermediate data. Allow several gigabytes for downloads, temporary data and both copies of the final pack. Source providers see requested regions. Route names and GPX files stay local. The recipe uses Python 3.13, curl and the repository's [heavy queue](AGENTS.md). Use a new destination for each output directory.

```sh
python3 -m venv .build/survey-env
py=.build/survey-env/bin/python
"$py" -m pip install requests pillow numpy scipy lxml pyproj rasterio 'shapely>=2' mapbox-earcut opencv-python-headless
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
work=.build/survey
mkdir -p "$work"
coverage="$work/coverage.json"
"$py" scripts/photo-map.py --download-only --allow-partial --radius 270 \
  --gpx Resources/RSVE/Tracks/*.gpx --coverage "$coverage"
scripts/heavy -- "$py" scripts/photo-map.py --allow-partial --radius 270 \
  --gpx Resources/RSVE/Tracks/*.gpx --name 'RSVE · Hamburg 3D' --output "$work/hamburg"
scripts/heavy -- "$py" scripts/rsve-heights.py --pack "$work/hamburg" \
  --coverage "$coverage" --gpx Resources/RSVE/Tracks/*.gpx --gaps "$work/gaps.json" \
  --output "$work/heights"
"$py" scripts/rsve-ortho.py --coverage "$coverage" --fetch
scripts/heavy -- "$py" scripts/rsve-ortho.py --coverage "$coverage" --audit
"$py" scripts/rsve-survey.py fetch --coverage "$coverage"
for phase in index canopy regional; do
  scripts/heavy -- "$py" scripts/rsve-survey.py "$phase" --coverage "$coverage" || break
done
scripts/heavy -- "$py" scripts/rsve-survey.py combine --coverage "$coverage" \
  --heights "$work/heights" --gaps "$work/gaps.json" --hamburg "$work/hamburg" \
  --output "$HOME/Downloads/RSVE-Photo-Maps"
scripts/heavy -- "$py" scripts/rsve-survey.py details --coverage "$coverage" \
  --heights "$work/heights" --output "$work/details"
```

The `fetch` stage reuses completed files. Keep the same coverage report for every stage. Rebuild the intermediate folders when changing imagery, course geometry or inputs. The regional step groups missing zoom-18 cells into 2 × 2 meshes. Combining the northern part with Hamburg in one pack keeps both visible at the boundary. The combined surface is checked along each source GPX at intervals of at most 5 m. Surrounding areas can still have holes.

To inspect a rebuilt Game layer locally, place the generated `.detail` files in the local override directory above, preserving any existing overrides. To test the builder and run the offline app against a local pack, use

```sh
"$py" -B -m unittest discover -s scripts/tests -p test_rsve_survey.py
OPENBALLERN_RSVE_PACK="$HOME/Downloads/RSVE-Photo-Maps" \
  OPENBALLERN_MAP_PREVIEWS="$work/previews" scripts/heavy -- swift test --filter RSVESurveyTests
```

The optional integration test imports into temporary storage. With Metal and a preview directory it saves ride and overhead views at the same distances across all three settings.

## Sources and attribution

* [3D-Mesh Hamburg 2022](https://suche.transparenz.hamburg.de/dataset/3d-mesh-hamburg3) and [Hamburg DOP 2024](https://suche.transparenz.hamburg.de/dataset/luftbilder-hamburg-dop-zeitreihe-belaubt4). Freie und Hansestadt Hamburg, Landesbetrieb Geoinformation und Vermessung (LGV), Daten geändert. [Datenlizenz Deutschland – Namensnennung 2.0](https://www.govdata.de/dl-de/by-2-0). The mesh was cropped, repacked and sampled for heights.
* [LoD2 building models](https://www.schleswig-holstein.de/DE/landesregierung/ministerien-behoerden/LVERMGEOSH/Service/serviceGeobasisdaten/geodatenService_Geobasisdaten_LoD) and DOP20, ©GeoBasis-DE/LVermGeo SH/[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) (Quelle verändert). The builder reprojects and triangulates roof and wall surfaces and extracts simplified measurements. See the [provider terms](https://geodaten.schleswig-holstein.de/gaialight-sh/_apps/dladownload/lizenz.html).
* Niedersachsen DOP20, © GeoBasis-DE/LGLN 2026, Daten geändert. [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The [imagery notes](RSVEImagery.md) list the three state services and licences for the cropped and resampled photos. Use the actual retrieval year for future updates.
* [High Resolution Canopy Height Maps by WRI and Meta](https://registry.opendata.aws/dataforgood-fb-forests/), 2024, accessed 14 December 2026. Source imagery for CHM © 2016 Maxar. [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Cropped and smoothed for canopy relief and tree estimates.
* The [base maps](MapStudio.md#sources-and-attribution) include OpenFreeMap, © OpenMapTiles and © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). The extracted vector database and the derived footprint matches are available under the [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Mapzen terrain on AWS, Europe terrain data produced using Copernicus data and information funded by the European Union – EU-DEM layers.
