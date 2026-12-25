# Grand Prix surroundings

## Trackside features

© [OpenStreetMap contributors](https://www.openstreetmap.org/copyright).
The features database in [surroundings.json](surroundings.json) is available under
the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/).
This file contains the full machine-readable derivative. It includes local
extracts obtained via [Overpass](https://ovp.dresel.systems/) and converted to
metres east and south of each layout origin.

The builder classifies, simplifies and splits nearby building footprints, stands,
pits, water, woodland, sand and barriers. It infers missing heights from storey
counts or building type, widens pit lanes to strips and trims scenery away from
the course. Coverage depends on local mapping. Historic layouts use the present
surroundings, including places where the circuit has since been redeveloped.

The Albert Park pit buildings also serve community sports clubs, as described
in [Parks Victoria's Albert Park Sports Management Plan](https://www.parks.vic.gov.au/-/media/project/pv/main/parks/images/corporate-site/projects/albert-park-pavilion-at-oval-one/albert-park-sports-management-plan---feb-2026.pdf#page=112).
The builder identifies their race-day use and that of several unnamed pits
from the positions of mapped roads and structures.

## Elevations

[Mapzen Terrain Tiles](https://registry.opendata.aws/terrain-tiles/) provide
the independent elevation profiles. The builder samples Terrarium heights along
the route and smooths across the lap boundary. Terrain models may include
vegetation, buildings and bridges. The profiles are estimates of road height.

For several circuits the builder adjusts relief using the elevation differences
in [Formula 1's 2016 survey](https://www.formula1.com/en/latest/article/highs-and-lows-which-f1-track-has-the-most-elevation-changes-.7I9JEcBw3R2AqXbnJ6hyvc).
It treats Jeddah as flat following the circuit's
[track hire brochure](https://www.jeddahcircuit.com/pdfs/track-hire-brochure.pdf).
It also compensates for rooftop heights near Monaco's tunnel, Baku's waterfront
and noisy terrain readings near the lake in Buenos Aires.

[Terrain provider credits](https://github.com/tilezen/joerd/blob/master/docs/attribution.md)

* ArcticDEM terrain data DEM(s) were created from DigitalGlobe, Inc., imagery and
  funded under National Science Foundation awards 1043681, 1559691, and 1542736.
* Australia terrain data © Commonwealth of Australia (Geoscience Australia) 2017.
* Austria terrain data © offene Daten Österreichs – Digitales Geländemodell (DGM)
  Österreich.
* Canada terrain data contains information licensed under the Open Government
  Licence – Canada.
* Europe terrain data produced using Copernicus data and information funded by the
  European Union - EU-DEM layers.
* Global ETOPO1 terrain data U.S. National Oceanic and Atmospheric Administration
* Mexico terrain data source: INEGI, Continental relief, 2016.
* New Zealand terrain data Copyright 2011 Crown copyright (c) Land Information New
  Zealand and the New Zealand Government (All rights reserved).
* Norway terrain data © Kartverket.
* United Kingdom terrain data © Environment Agency copyright and/or database right
  2015. All rights reserved.
* United States 3DEP (formerly NED) and global GMTED2010 and SRTM terrain data
  courtesy of the U.S. Geological Survey.
