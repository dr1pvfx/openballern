# Grand Prix course data

The offline course database in `layouts.json` covers the 160 layouts at 78
venues in the cited World Championship records through 2026. The records
include Indianapolis 500 championship rounds. They exclude tests, exhibition
events, proposed circuits and non-championship races.

## Attribution and licensing

The database, including its OpenStreetMap-derived geometry and registration
data, is available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/).
Individual source materials retain their licenses and attribution below.

- [F1DB v2026.23.0](https://github.com/f1db/f1db/releases/tag/v2026.23.0),
  [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The importer joins
  circuit, layout, race and country tables. It shortens some names, groups
  race years into ranges and uses each layout's last championship race for
  its distance. The Indianapolis oval and original Kyalami use the opposite
  direction to the later layouts at their venues.
- [f1-circuits-svg by julesr0y](https://github.com/julesr0y/f1-circuits-svg/tree/8bc9b046249926d738bc83078d5592ad8303b0ba),
  copyright © 2026 f1-circuits-svg, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
  The importer traces vector paths, reconnects the figure-eight and
  combined tracks, places the grid, registers or scales the diagrams, rounds
  corners and reduces the number of points.
- [Formula 1 circuits by Tomislav Bacinger](https://github.com/bacinger/f1-circuits/tree/fda4a2f74728fa033c81ba8d3b628966a4a095d2),
  MIT license reproduced below. Selected geographic lines were projected
  into metres, repositioned along the lap and resampled. Shared stretches
  of other layouts informed the alignment of the corresponding diagrams.
- © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright),
  [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Raceways and roads
  from December 2026 Overpass extracts informed diagram registration.
  `scripts/grand-prix-layouts-osm.json` preserves the selected way IDs and
  longitude/latitude pairs for Okayama, Buddh, Fuji, the Indianapolis oval,
  Mosport and Yeongam. The importer joins and resamples those lines.

This is an unofficial interpretation of public data. No endorsement by the
rights holders, venues or championship is implied.

## Geometry and reproduction

Run `python3 scripts/grand-prix-layouts.py` from the repository root to
rebuild with Python 3.9+ and curl. The script verifies source hashes and
caches the files in `dist/grand-prix-layouts`. Use
`python3 scripts/grand-prix-layouts.py --check` to validate the bundled
roster, distances, spacing, turns and bridge crossings offline.

The `source` column of `scripts/grand-prix-layouts-anchors.csv` records
the geometry used for each layout.

| Source | Count | Geometry |
| --- | ---: | --- |
| `bacinger` | 36 | Geographic circuit lines |
| `osm` | 6 | Joined OpenStreetMap ways |
| `drawing` | 109 | Diagrams aligned to geographic references |
| `unregistered` | 9 | Diagrams scaled to published distance |

Each alignment uses the F1DB venue coordinates as its initial origin. For
drawings, `east,south` is the vector in metres corresponding to one positive
horizontal drawing unit. The vertical unit is the same vector rotated 90°
clockwise. `x,z` places the centre of the 500 × 500 drawing. These control
values come from matching surviving straights, bends and road sections to
the geographic references using a rotation, translation and uniform scale.
`startX,startZ` selects the nearest point to the approximate grid location.
Blank start columns preserve the first source point.

The output uses a local equirectangular projection with radius 6,371,008.8 m,
positive x east and positive z south. Each line starts at (0, 0) and closes
implicitly. For `mapped` courses the output latitude and longitude locate
that start. For the other nine they indicate the venue only.

Published lap distances and original spatial scale are stored independently.
Historic diagrams and start positions are approximate. A reconstructed
centreline can differ from the race distance by up to 9.7%, with the
largest difference at Aintree. The registration of a former course does
not establish which buildings existed there in a particular season.

## MIT license for the Bacinger data

Copyright (c) 2019-2025 Tomislav Bacinger

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
