# Hamburg photo maps

[Hamburg’s public 3D Mesh](https://www.govdata.de/suche/daten/oberflachenmodelle-hamburg-3d-mesh)
contains triangles and photographic textures reconstructed from oblique aerial images.
The [local builder](scripts/photo-map.py) selects the finest tiles in the published
2022 archive and converts them into a photo pack. It needs no account, key or AI model.

This is a reduced-resolution aerial survey. From the saddle, you may see softened
facades, trees fused with roofs, or gaps under bridges. Roads hidden by foliage can be
missing from the surface. GPX elevations can differ from the survey. Use the pack as
scenery, and keep the original course for navigation and gradients.

## Build a pack from a course

Use Python 3.9 or newer. From the repository root, create a local environment and
build the [Hamburg Außenalster circuit](Resources/Hamburg.gpx) in a new folder.

```sh
python3 -m venv .build/photo-env
.build/photo-env/bin/python -m pip install requests numpy pillow
scripts/heavy -- .build/photo-env/bin/python scripts/photo-map.py \
  --gpx Resources/Hamburg.gpx --radius 350 --name "Hamburg · Außenalster" \
  --output "$HOME/Downloads/Hamburg-3D"
```

For another Hamburg course, change the GPX, display name and output directory.
Use a GPX file of at most 16 MiB with track segments or route points. The default
350 m buffer expands to whole cells, about 91 m wide. A smaller `--radius`
reduces bandwidth and storage. The range is 0–1000 metres.

The default filter removes small disconnected pieces of the scan, such as
triangles suspended above roads. Some real details can also be isolated,
including fragments cut by a tile boundary. Add `--keep-fragments` to preserve
those pieces. Use a second output folder to compare both versions.

For the standalone builder exported by the app, run the script directly in the
folder containing it. The exported `tiles.json` is a JSON array of 1–32 zoom-14 Web Mercator
tile pairs, for example `[[8647,5293],[8648,5293]]`. This option takes whole areas
and needs no GPX. It can cover more ground and take longer than a buffered course.

```sh
python3 -m venv .venv
.venv/bin/python -m pip install requests numpy pillow
.venv/bin/python photo-map.py --tiles tiles.json --output "$HOME/Downloads/Hamburg-Area"
```

In **Real Life**, select the GPX route and open **Realistic → Local 3D maps →
Import 3D map**. Choose the completed folder containing `manifest.json`.
Keep its numbered `.mesh` and `.jpg` files together. The builder refuses
to overwrite an existing folder. It only creates the final folder once all tiles
have been converted.

## Network and coverage

The [municipal ZIP](https://www.daten-hamburg.de/opendata/fernerkundung_hoehenmodelle/3d-mesh/3D-Mesh_HH_2022.zip)
is over 13 GB. The builder reads its directory, opens the relevant district ZIPs by
byte range, and requests nearby entries together to reduce server load. It rejects
full-file responses. The server sees byte ranges, which can reveal the approximate
region. The GPX, names and area file stay on your machine.

Downloads are paced. Allow several minutes for the first run. If interrupted,
rerun the same command. One short remote check verifies the archive version,
then matching ranges are reused. The cache holds ZIP metadata and selected source
meshes in `~/.cache/openballern/photo-map` unless you pass `--cache PATH`.
You can remove that cache after conversion. The finished pack works offline.

The builder limits each job to 8,192 zoom-18 cells and checks that every sampled
GPX cell has published data. Edge cells can have partial coverage. In area mode,
the builder reports how many requested cells have data and omits unavailable cells.
Coverage ends at the survey boundary. Split longer courses or reduce the radius
if a job exceeds the cell or pack limits.

## Conversion and format

- Neighbouring groups of up to 2 × 2 source cells share a local coordinate frame.
  Fragments from adjacent district ZIPs are retained even when their cell IDs match.
- Each source B3DM contains a glTF 2.0 mesh, a JPEG texture and an Earth-centred
  `RTC_CENTER`. The source node rotation and 3D Tiles axis conversion cancel.
  Vertex offsets are rotated into local east, north and up. The survey’s local
  elevations are already encoded in these coordinates. Subtracting a second
  geoid offset would lower the scenery.
- The filter groups triangles that share positions rounded to the nearest
  millimetre, including vertices split at texture seams. It always keeps the
  largest surface in each output tile. It removes other disconnected groups
  only when they have at most 16 triangles and less than 160 m² of surface
  area. The filter leaves the surviving vertices and texture coordinates intact.
- Each JPEG atlas preserves the source pixel dimensions and UV seams. The encoder
  repacks the textures as RGB JPEG at quality 95. It drops zero-area triangles.
- The UTF-8 manifest contains `version` 1, `name`, `credit` and an ordered `tiles`
  array of origins with `latitude` and `longitude` in degrees and `altitude`
  in metres above sea level. Tile index 0 refers to `0.mesh` and `0.jpg`.
- A little-endian mesh starts with two unsigned 32-bit counts for vertices and
  triangles. Each vertex is five 32-bit floats for east, north, up in metres from
  its origin and normalized U, V with the image origin at the upper left.
  Three unsigned 32-bit vertex indices follow per triangle.

## Source and credit

Freie und Hansestadt Hamburg, Landesbetrieb Geoinformation und Vermessung (LGV).
[Oberflächenmodelle Hamburg – 3D-Mesh, 2022](https://www.govdata.de/suche/daten/oberflachenmodelle-hamburg-3d-mesh).
[Hamburg’s dataset and licence notice](https://suche.transparenz.hamburg.de/dataset/3d-mesh-hamburg3).
[Datenlizenz Deutschland – Namensnennung – Version 2.0 (dl-de/by-2-0)](https://www.govdata.de/dl-de/by-2-0).
The builder selects a geographic subset, converts coordinates,
filters isolated geometry by default, and repacks the original photographic
textures. Keep the provider, dataset link,
licence link and description of changes in the map credit. Downloaded source
files and finished photo maps are local to the user.
