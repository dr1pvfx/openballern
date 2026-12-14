# Aerial photography for the RSVE routes

The five [RSVE courses](Resources/RSVE/Tracks/README.md) share an offline aerial image cache. The acquisition tool requests the official state orthophotos at a common scale. The photographs supply surface colour. Heights and 3D geometry come from separate data.

## Sources and attribution

The following credits cover the 2026 download. The state services reprojected and resampled the aerial photos onto Web Mercator tiles. The route maps crop and combine this material. Keep the provider credits visible with the maps and retain links to the source datasets and licences when using these derivatives.

| Code | Source | Credit and terms |
| --- | --- | --- |
| SH | [Schleswig-Holstein DOP20, OpenGBD](https://service.gdi-sh.de/WMS_SH_DOP20col_OpenGBD?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetCapabilities) | © GeoBasis-DE/LVermGeo SH/[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) (Quelle verändert). [LVermGeo SH terms](https://geodaten.schleswig-holstein.de/gaialight-sh/_apps/dladownload/lizenz.html) |
| HH | [Hamburg DOP 2024, summer foliage](https://suche.transparenz.hamburg.de/dataset/luftbilder-hamburg-dop-zeitreihe-belaubt4) | Freie und Hansestadt Hamburg, Landesbetrieb Geoinformation und Vermessung (LGV), Daten geändert. [dl-de/by-2-0](https://www.govdata.de/dl-de/by-2-0) |
| NI | [Niedersachsen DOP20](https://opendata.lgln.niedersachsen.de/doorman/noauth/dop_wms?SERVICE=WMS&VERSION=1.3.0&REQUEST=GetCapabilities) | © GeoBasis-DE/LGLN 2026, Daten geändert. [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). [LGLN terms, section 7](https://www.lgln.niedersachsen.de/AGNB/-97401.html) |

The Hamburg request explicitly selects 2024. The restricted 2022 satellite imagery is excluded. The other services return their current aerial survey. Use the actual download year in the LGLN credit on future refreshes. Survey dates, lighting and foliage may vary at state boundaries.

## Rebuild the local cache

Use Python 3.9+, Pillow and curl from the repository root. Start with the plan. The second command requests missing files serially, and the final command decodes the complete images and records the sources.

```sh
python3 scripts/rsve-ortho.py
python3 scripts/rsve-ortho.py --fetch
scripts/heavy -- python3 scripts/rsve-ortho.py --audit
```

The default 270 m margin spans three zoom-18 cells on either side of the sampled GPX line. The five courses requested 17,408 such cells in December 2026. They fit in 531 complete zoom-15 tiles from Schleswig-Holstein (339), Hamburg (163) and Niedersachsen (29). The selected JPEGs total about 532 MiB. Allow extra space for partial responses near state boundaries.

To compare the plan with a Hamburg photo mesh coverage report, add `--coverage /path/to/coverage.json`. This checks that the zoom-15 tiles match the entire requested footprint, including areas with no available 3D mesh.

Each request sends a rectangular map extent and image parameters. The providers can infer the general area. The GPX files, route names, individual coordinates and ride details stay local. Run `--fetch` again after an interruption. At a state boundary the tool tries another source when the first layer has gaps. A tile with incomplete coverage is reported as an error.

Files are stored outside the repository in `~/.cache/openballern/rsve-ortho/`. Set `--cache` to use another directory on a filesystem that supports hard links. Source responses under `raw/` and selected files under `15/` share storage. Treat both as read-only. The audit writes `sources.json` with the provider code for each tile.

## Read the tiles

Use XYZ Web Mercator coordinates with the origin at the north-west corner. Each `15/{x}/{y}.jpg` is a north-up 2048 × 2048 RGB JPEG spanning eight by eight ordinary zoom-18 tiles, about 0.35 m per pixel at Hamburg. For zoom-18 tile `(u, v)`, open `15/{u // 8}/{v // 8}.jpg` and take the 256 × 256 block at pixel `(256 * (u % 8), 256 * (v % 8))`.
