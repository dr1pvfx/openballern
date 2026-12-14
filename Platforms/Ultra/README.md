# ULTRA for Mac

An optional Unreal Engine 5.9 view of a live openballern ride. It runs on Apple silicon. The existing app owns the workout, sensors, trainer, route, time, network and saves. Unreal renders the road, local surveys, your Garage bike and an articulated rider. Closing the Unreal window leaves the ride in the Mac app.

## Install the experimental edition

Unzip **openballern-ULTRA-macOS-arm64.zip** and move **openballern ULTRA.app** to Applications. It includes the game renderer, an animated cyclist with a fitted MetaHuman face and the base road kit. No editor installation is needed. Run one edition at a time. The apps share local rides and profiles, with separate update feeds. Choose ULTRA for the Unreal window or Normal for the integrated Metal view. For scanned Hamburg scenery follow [the import steps](#ride-a-local-hamburg-survey).

## Build and ride

**Normal** needs the existing Mac toolchain. It requires no Unreal installation, asset download or graphics prompt.

```sh
scripts/heavy -- swift build --product openballern
```

**Building ULTRA from source** needs Xcode with the Metal toolchain and Unreal Engine 5.9. The helper uses the default Epic installation. For another installation, point `UE_ROOT` at the directory containing `Engine`. Run these commands from the repository root. Each enters the shared build queue.

```sh
scripts/ultra.sh build
scripts/ultra.sh assets   # optional, downloads and imports the CC0 road kit, about 870 MiB of sources
scripts/ultra.sh metahuman   # optional, prepares a face using installed Creator core data
scripts/ultra.sh run      # choose Normal or ULTRA
```

Use `scripts/ultra.sh run --ultra` or `scripts/ultra.sh run --normal` to skip the prompt. The helper builds the editor module and a Swift debug executable with `OPENBALLERN_ULTRA`. Plain SwiftPM builds omit the launch code. Both configurations use the checkout's SwiftPM scratch directory. Run the desired build command when switching configurations.

To keep a local debug app after removing a worktree, set `OPENBALLERN_ULTRA_OUTPUT` to a new absolute directory and run `scripts/ultra.sh dev-app`. This reuses the Mac dev bundler and stages the Unreal module, project, config and generated content alongside `openballern ULTRA.app`. Keep that directory in place. The ad hoc signed app records its absolute paths locally and still needs the installed editor. It has no update feed.

### Ride a world or free roam

Open **openballern ULTRA**, choose **ULTRA** and use the original Mac window for setup and steering. The eight worlds are available offline. Their road profiles, sprint gates and landmark locations come from the same route generator as Normal. The Unreal view adds detailed foliage, textured surfaces, atmospheric lighting and glowing signs.

For a real street, open **Ride setup → Real Life → Free roam**. Choose a preset, enter coordinates or use a GPX start. Enable **Allow live scenery and weather** and choose **Use free roam**. Wait for a mapped street near the start. The existing map provider receives requests for the virtual area. The Mac app handles steering, terrain height, bridges and collision. The Unreal view follows the bike through intersections without drawing a fixed lane. If coverage stops, choose another start or wait for fresh data. Enter coordinates within the map provider's coverage. These are generated streets and buildings. A photographically scanned route needs its own survey.

For a fixed GPX, use the usual route picker. ULTRA draws the map data the host has available, including offline areas. A bare GPX still works without a map.

### Ride a local Hamburg survey

1. Open **openballern ULTRA**, choose **ULTRA** and return to the Mac control window. Choose a rider and bike in the Garage.
2. Open **Real Life → GPX route → Try Hamburg**. Select **Realistic**. If the route does not show **Installed**, use **Local 3D maps** to import a compatible [survey pack](../../Photogrammetry.md) first. Live data is optional.
3. Choose **Use route**, select a demo or your trainer and start the ride. The Unreal window shows speed, power, cadence and grade. Press **C** in the Mac window to cycle chase, wide, first person and drive side. Use the same window for pause, resume and finish. Press **V** in the Unreal window to toggle a front close-up.

The survey is local to your user account. Its coverage and capture resolution limit detail at street level. The host fits the scanned ground to the GPX, and Unreal adds a smooth lane for the tyres. The renderer fits a kerb and a narrow verge at the road edge and suppresses generic rocks and fences. When the optional tree is available, it adds inferred plantings where the survey rises next to the road. These extra trees are approximate. Fixed courses without a scan still have the animated rider and a procedural road.

The first shader build may take a while. During active riding the host hides its Metal view once the Unreal camera responds. It restores that view if updates stop. You can switch routes without relaunching the renderer.

## Optional art and disk use

- For a detailed head behind the racing visor, install **MetaHuman Creator core data** for 5.9 in the Epic launcher, then run `scripts/ultra.sh metahuman` before staging the app. It creates a new local character, aligns the head to the eye sockets, prepares skin textures and saves only the required geometry and materials. No cloud auto-rig, texture download, live Creator plugin or separate character service is used by the ride.
- This is a hybrid rider. The head follows the neck pose and gaze. Its expression is static. The cycling body, fabric folds, kit, contact points and joint motion come from the game. A bare face or round glasses use the Garage face, as does a checkout without the optional assets. The development build does not distribute Creator content.
- Set `OPENBALLERN_ULTRA_SCRATCH` to an existing writable directory for transient ride data. A staged debug app defaults to its own sibling `Scratch` directory.
- Set `OPENBALLERN_ULTRA_CACHE` to an existing, writable absolute directory to select the Unreal Zen cache. Leave it unset for engine defaults.
- Set `OPENBALLERN_ULTRA_ASSETS` to an absolute source directory on a large drive to reuse downloaded files. The default is `DerivedDataCache/Art` within this project.
- The explicit `assets` step uses Python 3, curl and an Unreal Python commandlet. It checks SHA-256 digests before importing [Asphalt 04](https://polyhaven.com/a/asphalt_04), [Grass Ground](https://polyhaven.com/a/grass_ground), [Boulder 01](https://polyhaven.com/a/boulder_01) and [Tree Small 02](https://polyhaven.com/a/tree_small_02) from [Poly Haven under CC0](https://polyhaven.com/license). It builds materials with physically scaled UVs, DirectX normal maps, ambient occlusion and roughness. The kit also uses [Fir Tree 01](https://polyhaven.com/a/fir_tree_01), [Coastal Cliff 02](https://polyhaven.com/a/coastal_cliff_02), [Namaqualand Cliff 01](https://polyhaven.com/a/namaqualand_cliff_01), [Snow 02](https://polyhaven.com/a/snow_02), [Sand 02](https://polyhaven.com/a/sand_02) and [Rock Face 03](https://polyhaven.com/a/rock_face_03). The imported rocks use their original glTF materials. The tree has about 2.06 million source triangles, including individually modelled leaves. The importer asks Nanite to preserve foliage area and targets 2% of the triangles for fallback geometry. Actual triangles drawn depend on view and hardware.
- The helper generates the cyclist, world and survey materials in `Content/Ride` automatically. Both that directory and the optional `Content/RoadKit` are local. The renderer uses basic materials and retains the original procedural trees when the kit is absent. Keep source art, generated packages and editor outputs out of Git. Close the editor before regenerating local assets.

## Checks

| Command | What it exercises |
| --- | --- |
| `scripts/heavy -- swift test --filter UltraRideTests` | Course and lap samples, GPX, unsupported positions, pause, socket backpressure, crank and wheel independence, cleat alignment across bike fits, mesh density and page reuse without UE |
| `scripts/ultra.sh check` | Launch an actual Unreal game process without graphics, send a demo ride, confirm the rebuilt mesh and camera acknowledgement, then exit |
| `scripts/ultra.sh capture` | Use Metal for a moving ride and write `UltraPortrait.png`, `UltraMotion.png` and `UltraCheck.png` under `Platforms/Ultra/Saved` |
| `scripts/ultra.sh hamburg` | Exercise actual local Hamburg survey decoding, projection, textured tiles and the moving rider in Metal. Requires the installed pack. Overwrites the same three local images |

## The ride boundary

A private Unix datagram socket pair passes one end as standard input to the child process. The host can drop stale frames when Unreal is busy. There is no network listener, MCP server or file watcher in the ride protocol. During a live ride byte 1 acknowledges a camera update with the rider loaded. Free roam also requires a street page. The packaged test checks a world-specific acknowledgement after the entire page is ready. The child exits on a four-byte `STOP` or ten seconds without a valid frame.

Each 2,036-byte little-endian `OBU2` frame contains six floats for the road anchor, distance, speed, grade, power and cadence, followed by 129 north/east/up samples two metres apart, three 32-bit IDs for rig, page and camera, and 32 joint poses. The camera word packs the view into bits 0–3 and world into bits 4–7. Higher bits are reserved for the editor frame counter. In free roam the ninth sample gives the solved wheel contact origin, and the samples describe its tangent. Translation uses signed tenths of a millimetre and the quaternion uses four signed 16-bit components. Swift computes the pose from the actual pedal clock, wheel travel, kit, body and road. Unreal interpolates it, transforms rigid sections and deforms triangles spanning joints. The camera can extrapolate up to 80 ms. Presentation never advances the simulation.

The host stages immutable bulk data off the main actor in a private per-launch directory. Numeric IDs resolve only inside this directory. `RIG1` holds the high-detail bike and rider. `MAP1` references the current set of `TIL1` indexed survey meshes with RGBA atlases or `GEO1` triangle batches with tree placements and carries attribution. A built-in course keeps the previous 100 m, the current block, four forward blocks and a floating horizon. Free roam and GPX use the host map revision. Unchanged tiles survive paging. Unreal imports at most one new tile per received frame with the same page budgets as the host. A clean shutdown removes the temporary files. Treat scratch data and screenshots as private.

## Capture a ride

With the editor and art installed, select Hamburg survey shots as `metres/view/frames` separated by commas. Use 0 for chase, 1 for wide, 2 for first person, 4 for drive side and 5 for portrait. Use a new directory each time. This test exports 3840 × 2160 PNGs at 30 simulation steps per second. It waits for the tiles at each start position. Allow a short lead-in for exposure and texture streaming. Set `OPENBALLERN_ULTRA_PREVIEW=1` for 720p scouting. Capture timing does not measure live frame rate.

```sh
OPENBALLERN_ULTRA_OUTPUT="$HOME/Movies/Alster-take-1" OPENBALLERN_ULTRA_TAKES="94/0/150,94/4/150" scripts/ultra.sh sequence
```

Prefix a take with a world name for a built-in course, e.g. `alpine/139/0/1,midnight/94/1/1`. The keys are `azure`, `dunes`, `fjord`, `alpine`, `blossom`, `canyon`, `ember` and `midnight`. The `gpx` prefix uses Hamburg with the offline map. The `berlin`, `hamburg`, `amsterdam`, `tokyo` and `manhattan` prefixes request live map data at public street starts. Use zero metres for a street start.

## Next milestones

The experimental view still lacks traffic, weather and multiplayer riders.

1. Let riders prepare richer areas locally by assembling versioned, pre-cooked meshes from deterministic placement data. Reuse prepared regions across routes and invalidate only changed cells.
2. After the Mac visual milestone, port the host boundary and platform services to Windows. Require DLSS Super Resolution, Frame Generation and Reflex integration from the first Windows ULTRA build. Profile hardware Lumen, ray-traced reflections, Nanite and shadow quality on real hardware. Track rendered and displayed FPS separately.
