# RSVE scenery

Choose a [club course](Resources/RSVE/Tracks/README.md) under **Real world → Routes → RSVE**. All five courses share the same landscape on overlapping roads. Reversing a ride uses the same scenery.

The rides use low-poly buildings and trees with an offline layer for roof colours, building heights, roof shapes and tree crowns. GPX positions and gradients follow the original course.

## Game measurements

The 196 bundled files contain 34,977 roof records and 62,226 estimated tree crowns. They add 34,679 roof colours and 26,657 height values. Of the heights, 12,896 come from matched state models and 13,761 from the Hamburg mesh. Counts refer to records in the corridor, including clipped footprints at tile edges.

The [builder](scripts/rsve-survey.py) matches existing Game footprints to nearby state building polygons by intersection over union, requiring a score above 0.42. It takes the highest roof vertex, the difference between ridge and eaves and a simplified [roof type](https://lgln-geodaten.niedersachsen.de/download/129183/Produkt-_und_Formatbeschreibung_LoD2.pdf). The existing bundled measurements also include approximate heights sampled from Hamburg’s 2022 mesh. The median aerial colour inside each outline excludes much of the surrounding foliage and deep shadow. The current game geometry determines ridge orientation. Unmatched houses keep their usual appearance for each field without a measurement.

Tree locations come from local peaks over 3.5 m in a smoothed canopy model. Crown widths use nearby canopy coverage. These are estimates, especially along hedges and continuous woodland. Existing mapped trunks take priority. The builder excludes crowns inside mapped buildings, and the renderer keeps the lane clear and limits the number of nearby trees.

Each `Vegetation/x-y.detail` is a raw DEFLATE stream containing a UTF-8 JSON object at XYZ zoom 14. Version 1 has `version`, `x`, `y`, `credit`, `roofs` and `trees`. Positions are fractions of a tile measured from the north-west, increasing east and south. Distances are in metres.

* Each roof stores the zero-based object index in the bundled map, bounding-box midpoint u and v, shape, height above ground, rise and packed RGB colour. Shapes are unknown (−1), flat (0), gabled (1), hipped (2) or pyramidal (3). Zero height and −1 colour retain the usual values. The renderer checks the midpoint before using the index.
* Each tree stores u, v, height and diameter. A local file under `~/Library/Application Support/OpenZwift/SurveyDetails/` can override a bundled tile. These files are read separately from shareable tiles.

## Rebuild on macOS

Use a fresh workspace for intermediate data. Source providers see requested regions. Route names and GPX files stay local. The recipe uses Python 3.13, curl and the repository's [heavy queue](AGENTS.md).

```sh
python3 -m venv .build/survey-env
py=.build/survey-env/bin/python
"$py" -m pip install requests pillow numpy scipy lxml pyproj rasterio 'shapely>=2' opencv-python-headless
export OPENBLAS_NUM_THREADS=1 OMP_NUM_THREADS=1
scripts/heavy -- "$py" scripts/rsve-ortho.py --fetch
scripts/heavy -- "$py" scripts/rsve-survey.py fetch
scripts/heavy -- "$py" scripts/rsve-survey.py index
scripts/heavy -- "$py" scripts/rsve-survey.py canopy
scripts/heavy -- "$py" scripts/rsve-survey.py details --output .build/survey/details
```

The fetch stages reuse completed downloads. Use the same corridor radius for every stage. Rebuild the intermediate folders when changing imagery, course geometry or inputs.

To inspect a rebuilt layer, place the generated `.detail` files in the local override directory above, preserving any existing overrides. To verify the builder and the bundled layer, run

```sh
"$py" -B -m unittest discover -s scripts/tests -p test_rsve_survey.py
scripts/heavy -- swift test --filter RSVESurveyTests
```

## Sources and attribution

* [3D-Mesh Hamburg 2022](https://suche.transparenz.hamburg.de/dataset/3d-mesh-hamburg3) and [Hamburg DOP 2024](https://suche.transparenz.hamburg.de/dataset/luftbilder-hamburg-dop-zeitreihe-belaubt4). Freie und Hansestadt Hamburg, Landesbetrieb Geoinformation und Vermessung (LGV), Daten geändert. [Datenlizenz Deutschland – Namensnennung 2.0](https://www.govdata.de/dl-de/by-2-0). The mesh was cropped, repacked and sampled for heights.
* [LoD2 building models](https://www.schleswig-holstein.de/DE/landesregierung/ministerien-behoerden/LVERMGEOSH/Service/serviceGeobasisdaten/geodatenService_Geobasisdaten_LoD) and DOP20, ©GeoBasis-DE/LVermGeo SH/[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) (Quelle verändert). The builder extracts simplified roof measurements from the building polygons. See the [provider terms](https://geodaten.schleswig-holstein.de/gaialight-sh/_apps/dladownload/lizenz.html).
* Niedersachsen DOP20, © GeoBasis-DE/LGLN 2026, Daten geändert. [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The [imagery notes](RSVEImagery.md) list the three state services and licences for the cropped and resampled photos. Use the actual retrieval year for future updates.
* [High Resolution Canopy Height Maps by WRI and Meta](https://registry.opendata.aws/dataforgood-fb-forests/), 2024, accessed 14 December 2026. Source imagery for CHM © 2016 Maxar. [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Cropped and smoothed for canopy relief and tree estimates.
* The [base maps](MapStudio.md#sources-and-attribution) include OpenFreeMap, © OpenMapTiles and © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). The extracted vector database and the derived footprint matches are available under the [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Mapzen terrain on AWS, Europe terrain data produced using Copernicus data and information funded by the European Union – EU-DEM layers.
