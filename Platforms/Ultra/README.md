# ULTRA for Mac

An optional Unreal Engine 5.9 view of a live openballern ride. This is a developer build for Apple silicon. The existing app owns the workout, sensors, trainer, route, time, network and saves. Unreal receives the road and instruments. Closing the Unreal window leaves the ride in the Mac app.

## Build and ride

**Normal** needs the existing Mac toolchain. It requires no Unreal installation, asset download or graphics prompt.

```sh
scripts/heavy -- swift build --product openballern
```

**ULTRA** needs Xcode with the Metal toolchain and Unreal Engine 5.9. The helper uses the default Epic installation. For another installation, point `UE_ROOT` at the directory containing `Engine`. Run these commands from the repository root. Each enters the shared build queue.

```sh
scripts/ultra.sh build
scripts/ultra.sh assets   # optional, downloads and imports the CC0 road kit, about 182 MiB of sources
scripts/ultra.sh run      # choose Normal or ULTRA
```

Use `scripts/ultra.sh run --ultra` or `scripts/ultra.sh run --normal` to skip the prompt. The helper builds the editor module and a Swift debug executable with `OPENBALLERN_ULTRA`. Plain SwiftPM builds omit the launch code. Both configurations use the checkout's SwiftPM scratch directory. Run the desired build command when switching configurations.

Start a demo or ride a fixed course from the usual app window. Use that window for controls and keyboard shortcuts. The second window shows a first-person road with speed, watts, cadence and grade. The first shader build may take a while. During active riding the host hides its Metal view once the Unreal camera responds. It restores that view if updates stop. Free roam returns to Normal for the rest of the session. Restart to open ULTRA again.

## Optional art and disk use

- Set `OPENBALLERN_ULTRA_CACHE` to an existing, writable absolute directory to select the Unreal Zen cache. Leave it unset for engine defaults.
- Set `OPENBALLERN_ULTRA_ASSETS` to an absolute source directory on a large drive to reuse downloaded files. The default is `DerivedDataCache/Art` within this project.
- The explicit `assets` step uses Python 3, curl and an Unreal Python commandlet. It checks SHA-256 digests before importing [Asphalt 04](https://polyhaven.com/a/asphalt_04), [Grass Ground](https://polyhaven.com/a/grass_ground), [Boulder 01](https://polyhaven.com/a/boulder_01) and [Tree Small 02](https://polyhaven.com/a/tree_small_02) from [Poly Haven under CC0](https://polyhaven.com/license). It builds materials with physically scaled UVs, DirectX normal maps, ambient occlusion and roughness. The imported rock uses its original glTF materials. The tree has about 2.06 million source triangles, including individually modelled leaves. The importer asks Nanite to preserve foliage area and targets 2% of the triangles for fallback geometry. Actual triangles drawn depend on view and hardware.
- Generated content under `Content/RoadKit` is local. The renderer uses basic materials and omits trees and rocks when the kit is absent. Keep source art, generated packages and editor outputs out of Git. Close the editor before regenerating local assets.

## Checks

| Command | What it exercises |
| --- | --- |
| `scripts/heavy -- swift test --filter UltraRideTests` | Course and lap samples, GPX, unsupported positions, pause, socket backpressure and disconnect, without UE |
| `scripts/ultra.sh check` | Launch an actual Unreal game process without graphics, send a demo ride, confirm the rebuilt mesh and camera acknowledgement, then exit |
| `scripts/ultra.sh capture` | Use Metal and save a fresh 1280 × 720 check to `Platforms/Ultra/Saved/UltraCheck.png` |

## The ride boundary

A private Unix datagram socket pair passes one end as standard input to the child process. The host can drop stale frames when Unreal is busy. There is no network listener, MCP server or file watcher in the ride protocol. The only reply is byte 1 after the camera updates. The child exits on a four-byte `STOP` or ten seconds without a valid frame.

Each `OBU1` datagram is self-contained and 1,576 bytes long. After the four ASCII bytes come six little-endian 32-bit floats for the first sample distance, absolute course distance, speed in m/s, grade in percent, power in watts and cadence in rpm. The remaining 129 triples are points in metres, two metres apart, ordered north, east, up. Positions use the course origin. The host sends no latitude, longitude, profile or credentials. Unreal converts to centimetres, updates the route mesh at 32 m intervals or on changed geometry and interpolates its camera between samples. A late snapshot allows at most 80 ms of extrapolation. Presentation never advances the simulation.

## Next milestones

This first view proves the host boundary. It has a procedural road, markings, sun, sky, fog, fences and optional instanced trees and rocks. The scenery is shared across courses. There is no bike, animated rider, geographic scenery, traffic, weather, multiplayer rendering or free-roam collision in Unreal yet.

1. Match the bike, kit and rider pose on a short Hamburg route. Feed the map builder's decoded height grid, street lines, buildings and vegetation into Unreal before either renderer makes triangles.
2. Stream dynamic cells along arbitrary GPX routes. Let riders prepare richer areas locally by assembling versioned, pre-cooked meshes from deterministic placement data. Reuse prepared regions across routes and invalidate only changed cells.
3. After the Mac visual milestone, port the host boundary and platform services to Windows. Require DLSS Super Resolution, Frame Generation and Reflex integration from the first Windows ULTRA build. Profile hardware Lumen, ray-traced reflections, Nanite and shadow quality on real hardware. Track rendered and displayed FPS separately.
4. Keep two independently downloadable editions built from the same commit. Normal keeps its current packaging. ULTRA will need a cooked, bundled Unreal game, the compatible Swift host, base content, a separate update feed and an offline Normal fallback. The editor-based helper does not package, sign, publish or update either edition.
