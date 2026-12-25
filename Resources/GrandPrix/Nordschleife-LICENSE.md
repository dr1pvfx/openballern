# Nordschleife track and terrain

`Nordschleife.json` represents the full modern lap at the Nürburgring.
The [circuit operator](https://nuerburgring.de/info/nuerburgring/records?locale=en)
specifies the T13 timing line and 20,832 m distance. The lap continues
through Döttinger Höhe and the T13 straight. The separate Grand Prix archive
has its own historical 22,835 m Nordschleife layout.

## Sources and reuse

- Track geometry, names, widths, buildings, rails, fences and land cover
  © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright)
  under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/).
  The source snapshot dated 24 December 2026 came from
  [Overpass](https://ovp.dresel.systems/). The adapted map database is
  available under the same license.
- Elevation, crossfall and terrain adapted from the
  [Rhineland-Palatinate 1 m digital terrain model](https://geoshop.rlp.de/opendata-dgm1.html),
  [2025 GeoTIFFs in the Ahrweiler district index](https://geobasis-rlp.de/data/dgm1/current/meta4/dgm1_tif_07131.meta4).
  ©GeoBasis-DE / LVermGeoRP2026, dl-de/by-2-0, www.lvermgeo.rlp.de [Daten bearbeitet].
  [Data licence Germany – attribution – version 2.0](https://www.govdata.de/dl-de/by-2-0)
  and [the publisher's credit instructions](https://lvermgeo.rlp.de/geodaten-geoshop/open-data)
  apply to these heights. Retain the source acknowledgment and identify further changes.

## How the lap is measured

The importer follows 53 connected, directed raceway ways from OSM way
[41395670](https://www.openstreetmap.org/way/41395670) back to itself,
excluding the GP connectors, pit lane and public entry. The nearest point
on that way to [Start-Ziel T13](https://www.openstreetmap.org/node/344795876)
sets the local origin. Layout coordinates are metres east and south of
that point. The map is a local approximation. Raw line segments total
about 20.792 km. Before export a 4 m Gaussian fit smooths abrupt changes
in heading due to uneven digitisation, keeping T13 fixed. The resulting
knots are about 3 m apart on tighter bends and 12 m apart elsewhere.
The same cubic interpolation as the app distributes stations and section
widths over the official distance. Sections may repeat names where OSM
records a change in width.

Each station has one centre height and one crossfall value per metre,
including the repeated finish sample. Heights are metres above NHN in
DHHN2016. The import samples 28 state survey tiles in ETRS89 / UTM 32N
at the centre and two metres either side. Crossfall is the right height
minus the left height, divided by four metres. Positive slope places
the rider's right edge uphill. The data measures ground, so the five
places where the bare-earth grid falls to a road below a bridge use
interpolated deck heights and slopes between the approaches. Circular
Gaussian filters with standard deviations of 4 m for height and 5 m for
crossfall suppress survey noise while preserving the sharp crests.

The sparse terrain array stores east and south indices in 10 m cells
and height in decimetres above NHN, covering about 170 m either side.
Its underlying ground remains continuous below bridges. Building heights
fall back to estimates where untagged. Rails and fences follow mapped
ways, split for rendering. Forest polygons are clipped and simplified.
All positions, widths, elevations and cambers are estimates for the ride.
The centre crossfall alone cannot capture the shapes of the Karussell bowls.

## Refreshing and checking

The offline check needs only Python 3.9 or newer. Rebuilding also uses
curl, NumPy, Shapely, Pillow, pyproj and Rasterio. The December 2026 import
used NumPy 2.5.5, Shapely 2.2.0, Pillow 13.0.0, pyproj 3.8.0 and Rasterio
1.5.2. Run from the root of a managed worktree.

```sh
python3 scripts/nordschleife-data.py --check
scripts/heavy -- python3 -B scripts/nordschleife-data.py --fetch
scripts/heavy -- python3 -B scripts/nordschleife-data.py --verify
```

The fetch option downloads missing inputs to `dist/nordschleife` and
writes the packaged file. With no flags the importer uses those local
inputs. The verify option compares the cached rebuild byte for byte.
Live OSM and indexed GeoTIFFs can change. When refreshing the data, check
the index, source dates, bridge stations, named turns and asset placement
against the new line before accepting differences.
