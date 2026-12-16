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
Use GPX files totalling at most 16 MiB with track segments or route points. The default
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

## Ride on Windows, Linux or WebGL

Use a [development build](Platforms/README.md#build-from-source). The original Alpha Stage 2 release predates these controls.

1. In **Ride setup**, import the matching GPX, or choose **Atlas routes and real streets** and load a start inside your survey for steerable free roam. The GPX can come from Companion. For a local-only ride, use a GPX file and leave weather and multiplayer off.
2. Open **Local 3D photo map**. Choose **Open folder** for the builder output above or **Open .photomap** for a native archive. On the Mac, imported archives live in `~/Library/Application Support/OpenZwift/PhotoMaps/`. Transfer the complete archive to your riding device. Keep the original survey credits with it.
3. Check the displayed name and tile count. Start the ride. The HUD shows how many textured tiles are resident. Ride into coverage if the map covers only part of the course. Choose **Remove map** in setup to return to regular scenery.

The browser reads file slices in this tab. The launcher and server receive no photo files. Select the pack again after reloading. The client checks the archive index before use, then verifies each requested mesh and JPEG together before decoding them in a worker. Folder imports use the same geometry and image limits. They have no archive checksum. Unsupported or damaged patches fall back to ordinary scenery.

The renderer keeps up to 32 nearby textured patches, subject to tighter triangle, pixel and mesh budgets. Survey heights blend toward GPX elevations or mapped streets near the lane. Some bridges, foliage, holes in the scan and large elevation differences remain visible. In free roam, steering, terrain height and building collisions use Atlas. Loading a local survey does not provide missing street coverage.

## Courses that leave Hamburg

By default, the builder stops if any sampled course cell lacks a municipal scan.
Use `--allow-partial` to build just the surveyed sections. List several files
after `--gpx` to download overlapping areas once. Each path and track segment
is sampled independently.

Together, the five [RSVE courses](Resources/RSVE/Tracks/README.md) extend
beyond the survey. For the 270 m buffer below, Hamburg publishes mesh fragments
for 6,903 of 17,408 requested zoom-18 cells. These include Deichrundfahrt and
Nikolausfahrt, the Hamburg ends of both northwestern loops and part of the
100 km Sunday ride. Mesh availability in a cell does not guarantee that
every point in it has a surface.

From the repository root, cache the survey ranges first. Allow about 1.5 GiB
of network traffic and several gigabytes of free disk space for this example.
The conversion step uses the same cache and writes a new local pack.

```sh
.build/photo-env/bin/python scripts/photo-map.py --download-only \
  --gpx Resources/RSVE/Tracks/*.gpx --allow-partial --radius 270
scripts/heavy -- .build/photo-env/bin/python scripts/photo-map.py \
  --gpx Resources/RSVE/Tracks/*.gpx --allow-partial --radius 270 \
  --name "RSVE · Hamburg 3D" --output "$HOME/Downloads/RSVE-Hamburg" \
  --coverage "$HOME/Downloads/RSVE-Hamburg-coverage.json"
```

The optional `--coverage` report lists zoom-18 Web Mercator `[x,y]` pairs.
`requested` is the union of buffered courses, `centres` records cells along
the sampled tracks, `covered` identifies cells with at least one source mesh,
and `missing` lists the remaining cells. The report can reveal route locations.
Keep it outside the map folder. It is written after reading the archive index,
so it can exist even if the download is interrupted. When resuming, omit
`--coverage` or choose a new filename.

### Check the surface and sample heights

The optional [height sampler](scripts/rsve-heights.py) checks for small gaps
inside nominally covered cells by intersecting the finished triangles with
the GPX line at intervals of at most 5 m in Hamburg. The output gaps file
contains zoom-18 pairs with at least one uncovered sample. Combine that list
with `missing` to identify where another scenery source may be needed.
For these five routes, the 2022 survey has ten such cells along the sampled
lines. Nine are on the 100 km ride and one is shared by Hausrunde and
Sonntagsrunde 50. Deichrundfahrt and Nikolausfahrt have continuous sampled
coverage.

```sh
scripts/heavy -- .build/photo-env/bin/python scripts/rsve-heights.py \
  --pack "$HOME/Downloads/RSVE-Hamburg" --gpx Resources/RSVE/Tracks/*.gpx \
  --coverage "$HOME/Downloads/RSVE-Hamburg-coverage.json" \
  --gaps "$HOME/Downloads/RSVE-Hamburg-gaps.json"
```

The sampler creates `~/.cache/openballern/rsve-heights`. Use `--output` to
choose another new directory. Each `{x}-{y}.npy` is one zoom-17 Web Mercator
tile covering four zoom-18 cells. Its 128 × 128 north-up Float32 array stores
the highest surface in metres above sea level at each pixel centre. Rows
increase southward and columns eastward. Missing samples are NaN. Roofs,
trees and bridges can hide the ground. Omit `--gpx`, `--coverage` and `--gaps`
together to generate only the rasters.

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

Each job can convert up to 8,192 zoom-18 cells. Partial GPX mode can search
up to 65,536 cells before selecting the available subset. In area mode, the
builder reports how many requested cells have data and omits unavailable cells.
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
