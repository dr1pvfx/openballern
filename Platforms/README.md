# Windows, Linux and browser rides

**Decision for the prototype.** Use one [WebGL 2](https://developer.mozilla.org/en-US/docs/Web/API/WebGL2RenderingContext) renderer for the website and both desktop experiments. Keep Swift and Metal as the shipping Mac client. Let measured performance and device reliability decide whether the desktop client eventually needs its own native renderer.

WebGL covers drawing. The rest of the app still needs a portable ride loop, controls, persistence, audio, online sessions and a reliable trainer connection. The current [Swift package](../Package.swift) builds a Mac app. SwiftUI, AppKit, MetalKit, Apple's SIMD helpers and CoreBluetooth won't come along by changing its target triple. The Linux multiplayer service is a different executable.

## Try the prototype

The development build shows **300 m of Azure Coast**. Switch between chase, wide and side views with C, use Space to pause or play and the circular arrow to restart. Reduced motion starts paused. No account, device scan, trainer writes, uploads or map requests. The browser does all the drawing locally.

On a Mac with the project's Swift/Xcode setup and Go 1.22 or later, from the repository root run

```sh
scripts/ride-lab.sh
dist/ride-lab/ride-local
```

The launcher opens the default browser on a random loopback port. Keep the process running while riding and press Ctrl+C in the terminal to stop it. Use `-no-open` to print the URL or `-check` to check the embedded files over loopback and exit.

| Output in `dist/ride-lab/` | Purpose |
| --- | --- |
| `web/` | Static bundle with relative URLs. Serve over HTTP(S) with a trailing slash. |
| `ride-windows-amd64.exe` | Unsigned Windows x64 development launcher |
| `ride-linux-amd64` | Linux x64 development launcher, uses `xdg-open` |
| `ride-local` | Host build for local testing |

`scripts/ride-lab.sh web` exports just the web bundle. The default **Demo replay** uses a 10 Hz trace from `Ride.advance`. The client interpolates route position and joint poses in real time. See [Export.swift](Export.swift) for the versioned scene format. It includes a stock bike, one rider, the horizon, five 100 m scenery blocks, a road frame every metre and 96 poses for one pedal cycle. The shader handles wheel roll separately. This sample contains 160,785 triangles and a 9.4 MiB scene before compression. Lighting, shadows and rider motion are simplified. Weather, traffic, online play and ride recording are outside this prototype.

The **Simulated ride** build accepts a power slider. Follow the [physics build instructions](physics/README.md), then run `OPENBALLERN_PHYSICS_WASM=.build/portable-physics/physics.wasm scripts/ride-lab.sh`. It uses an 84 kg reference setup, standard air and a fixed 85 rpm while applying power. The browser calls `speed(previousMps, wheelWatts, gradePercent, seconds)` then `meters()` for the step distance. Cadence is synthetic. This only exercises the road integrator.

After an export, `scripts/ride-lab.sh desktop` rebuilds the launchers using Go and the staged web directory, independent of Xcode. Only the listed assets enter the Go embed directory. The regular Mac and server packaging scripts ignore the lab.

### Verification

- `scripts/ride-lab.sh` runs the Go tests and exercises the local launcher's HTTP handler. Cross-compilation alone doesn't verify either target runtime.
- With Playwright resolvable by Node and Chrome installed, run `scripts/heavy -- node scripts/ride-lab-smoke.cjs`. It starts the local launcher, checks actual geometry pixels, motion, controls, a narrow viewport and the WebGL-unavailable state. Set `RIDE_CAPTURE` to a PNG path for a screenshot.
- For an existing Windows OpenSSH build host with the default cmd.exe shell, SFTP and Ubuntu under WSL, first verify `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes YOUR_ALIAS hostname`. Then run `scripts/ride-lab-box.sh YOUR_ALIAS`. It transfers only the two dev launchers into a unique directory, runs each with `-check` and cleans up. Keep SSH aliases, keys and LAN details outside the repository. No SDK, persistent runner or Windows Go installation is required.
- The box check covers startup and embedded file serving. Verify real GPU drivers, default browser launch, audio and physical BLE separately in interactive Windows and Linux sessions. WSL is useful for a Linux executable check. It cannot certify a native Linux desktop.

## Route to a full client

Work in this order while the Mac app evolves. Keep each boundary independently testable. The lab can be removed without changing a saved ride, the shipping binaries or the server.

| Stage | Change | Evidence before expanding |
| --- | --- | --- |
| 1. Portable simulation | Use [Swift WebAssembly](https://www.swift.org/documentation/articles/wasm-getting-started.html) for the scalar physics. Separate telemetry, time, route samples and settings from app services. Pull in cadence, laps, intervals, drafting and recording incrementally. | Run identical traces against native Swift and Wasm. Start with the [reference tests](../Tests/OpenZwiftTests/RoadPhysicsTests.swift), then cover coasting, stops, pause/resume, stale samples, splits and finish times. |
| 2. One complete world | Stream versioned mesh blocks ahead of the rider, reuse a bounded GPU buffer pool and cache by course and asset version. Split scenery, bike, rider and animation assets. Keep [WorldMesh](../Sources/OpenZwift/Scene/WorldMesh.swift) as the export boundary while the designs change. | Ride a complete 8 km Azure Coast lap and cross the seam without a stall. Measure frame times, memory, cold load and download size on integrated GPUs before exporting all eight worlds. Test context loss and offline restart. |
| 3. Website ride | Mount a separate opt-in `/ride/` page. Reuse the site's account, setup, workout and garage UI where available. Add browser-local saves and FIT/GPX file import and export. Request audio, microphone and gamepad capabilities only when used. | Check desktop Chrome, Edge, Firefox and Safari, keyboard/touch, tab suspension, save recovery and a useful fallback. Existing landing, account and download routes keep working without the bundle. |
| 4. Online parity | Reuse the [Go protocol](../Multiplayer.md) and server authority. Add browser session support as described below, then group ride, reconnection, presence and optional voice. | A Mac and a browser can join the same demo room, reconnect without duplicate riders, revoke access and end the ride. Demo data stays out of ranked results. |
| 5. Device adapters | Keep [packet parsing](../Sources/OpenZwift/Devices/BikePackets.swift) and [trainer policy](../Sources/OpenZwift/Devices/TrainerControl.swift) separate from the transports. Start read-only. Use native adapters if the browser lacks a reliable transport. | Test fake sensors first, then physical power, cadence, heart rate and shifting. Require physical verification of control acquisition, minimum load, stale cadence, failed writes, disconnect, pause and release on each platform before enabling resistance. |
| 6. Desktop distribution | Evaluate an embedded browser window with a narrow native device bridge against the current browser launchers. Add per-user storage, audio, update and installer work only after choosing the host. | Clean Windows and Linux installations, no developer tools, repeatable offline rides, no orphan service, and verified uninstall. Treat signing, installers, downloads and deployment as separate release work. |

### Boundaries worth keeping

- **Website.** [Server/site.go](../Server/site.go) explicitly permits selected pages and asset types. Add a dedicated route and exact manifest for the ride assets, including binary geometry and `application/wasm`. Update [server packaging](../scripts/package-server.sh) and test isolation and MIME types together. Scope [`wasm-unsafe-eval`](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Content-Security-Policy/script-src) to the ride document when needed. Keep the rest of the site's policy unchanged. No general file server or directory listing.
- **Sessions.** The current ride upgrade is authenticated and [socket.go](../Server/socket.go) limits query parameters. The [browser WebSocket constructor](https://developer.mozilla.org/en-US/docs/Web/API/WebSocket/WebSocket) accepts a URL and subprotocols without arbitrary authorization headers. Design a same-origin, session-bound upgrade with explicit origin checks and revocation tests. Keep long-lived credentials out of URLs and preserve the native handshake.
- **Devices.** [Web Bluetooth](https://developer.mozilla.org/en-US/docs/Web/API/Web_Bluetooth_API) has limited browser support. Offer demo mode universally. Prototype [Windows GATT](https://learn.microsoft.com/en-us/windows/apps/develop/devices-sensors/gatt-client) and [Linux BlueZ](https://bluez.readthedocs.io/en/latest/gatt-api/) behind a typed adapter. Give one process ownership of trainer control and a release path independent of frame rate. The present loopback host serves assets only.
- **Maps.** Keep Apple's Real view Mac-only. Carry GPX distance, elevation and grade into Game mode first, with offline terrain. Add optional public scenery and free roam later with attribution, provider limits and user consent. Hide the Real switch on unsupported clients. Keep imported tracks local unless the rider explicitly shares them.
