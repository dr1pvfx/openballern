# Mapped vegetation and roadside objects

The `.veg` files below contain OpenStreetMap data. See [RSVE scenery](../../RSVESurvey.md) for the separate `.detail` files with roof measurements, aerial colours and canopy estimates, including source credits and rebuild instructions.

This offline layer covers 249 zoom-14 Web Mercator tiles. The 241 RSVE tiles and 10 Hamburg sample tiles overlap in two places. The app can reuse each tile on other rides. The pack contains mapped features only. A gap in the survey says nothing about whether an object exists on the ground.

The December snapshot contains 72,864 unique mapped tree positions, including 58,180 with a crown diameter, and 12,697 roadside points. The 1,466 tree row pieces, 3,062 hedge pieces and 7,747 polygon pieces can include multiple parts of a single mapped feature. One tile has no matching features.

## Data and license

© [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). This extracted and transformed database is available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/).

The 12 December 2026 OpenStreetMap extracts were retrieved on 13 December 2026. The two Geofabrik extracts contain data up to 21:21 UTC. The BBBike extract covers the southern bank of the Elbe and has a 00:00 UTC data timestamp. Where extracts overlap, the builder prefers the first available geometry for a mapped object. These checksums identify the original files from the providers' download listings.

| Extract | MD5 |
| --- | --- |
| [Geofabrik Hamburg](https://download.geofabrik.de/europe/germany/hamburg.html) | `5744658ad54512005ad1e2acf3bbc712` |
| [Geofabrik Schleswig-Holstein](https://download.geofabrik.de/europe/germany/schleswig-holstein.html) | `9e583af25d6be79c594cb9a5b1116fd9` |
| [BBBike Hamburg region](https://download.bbbike.org/osm/bbbike/Hamburg/) | `0f6a570df9d71e04c0403a770b1b0b10` |

## Format

Each `x-y.veg` file contains a raw DEFLATE stream of UTF-8 JSON with `version` 1, tile indices `x` and `y`, and an `objects` array. Each object has a `kind` and normalized `points` relative to the northwest corner, increasing east and south. Lines and polygons are clipped at tile boundaries. Long shapes are split into pieces of up to 256 points. Polygon holes stay clear. Polygon rings omit the closing point.

| Geometry | Kinds |
| --- | --- |
| Point | tree, bench, bicycle_parking, bus_stop, post_box, waste_basket, bollard |
| Line | tree_row, hedge |
| Polygon | orchard, vineyard, scrub, wetland, meadow, garden, pitch |

Vegetation can also carry surveyed `height` and `diameter_crown` in metres, `leaf_type` and `leaf_cycle`. The builder omits unknown units, unsupported tag values, names and identifiers. Roadside points contain only kind and position.

## Rebuilding

The following commands use Python 3.13 and fetch current regional extracts. The data providers periodically replace earlier snapshots, so output may change. The builder reads the course coverage and performs all clipping locally.

```sh
python3 -m venv .build/veg-env
.build/veg-env/bin/python -m pip install osmium==4.4.0 shapely==2.2.0 numpy==2.5.5
mkdir -p .build/veg-src
for area in hamburg schleswig-holstein; do
    curl -fsSL "https://download.geofabrik.de/europe/germany/$area-latest.osm.pbf" -o ".build/veg-src/$area.osm.pbf"
done
curl -fsSL https://download.bbbike.org/osm/bbbike/Hamburg/Hamburg.osm.pbf -o .build/veg-src/Hamburg-region.osm.pbf
scripts/heavy -- .build/veg-env/bin/python scripts/map-vegetation.py \
    .build/veg-src/hamburg.osm.pbf .build/veg-src/schleswig-holstein.osm.pbf \
    .build/veg-src/Hamburg-region.osm.pbf --output Resources/Vegetation
scripts/heavy -- .build/veg-env/bin/python -B -m unittest scripts.tests.test_map_vegetation
```

For an individual course, specify local regional extracts first and use `--tracks route.gpx` before `--output` to replace the bundled coverage with that course’s tile set. Use a separate output directory. Multiple tracks can cover up to 1,024 unique tiles per run with 32 MiB of combined GPX input. The script does not make network requests.
