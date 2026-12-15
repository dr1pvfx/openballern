# Windows, Linux and browser rides

**Decision for the prototype.** Use one [WebGL 2](https://developer.mozilla.org/en-US/docs/Web/API/WebGL2RenderingContext) renderer for the website and both desktop experiments. Keep Swift and Metal as the shipping Mac client. Let measured performance and device reliability decide whether the desktop client eventually needs its own native renderer.

WebGL covers drawing. The rest of the app still needs a portable ride loop, controls, persistence, audio, online sessions and a reliable trainer connection. The current [Swift package](../Package.swift) builds a Mac app. SwiftUI, AppKit, MetalKit, Apple's SIMD helpers and CoreBluetooth won't come along by changing its target triple. The Linux multiplayer service is a different executable.

## Alpha Stage 2

[Ride Azure Coast in a browser](https://ballern.finn.wtf/ride/) with WebGL 2, WebAssembly and gzip streaming support. Use the slider to set simulated power. Change camera with C, pause or play with Space and restart with the circular arrow. Reduced motion starts paused. The 8 km course loops automatically. This preview has no account, hardware control, online rooms, ride saves or map requests.

For offline use download the unsigned [Windows x64 launcher](https://github.com/dr1pvfx/openballern/releases/download/v0.2.0-alpha.1/ride-windows-amd64.exe) or [Linux x64 launcher](https://github.com/dr1pvfx/openballern/releases/download/v0.2.0-alpha.1/ride-linux-amd64) and [SHA256SUMS](https://github.com/dr1pvfx/openballern/releases/download/v0.2.0-alpha.1/SHA256SUMS). Compare the matching digest before running. Windows Device Guard blocked the unsigned executable on our test host. If your device blocks the launcher, use the [hosted ride](https://ballern.finn.wtf/ride/).

- In Windows PowerShell, run `Get-FileHash .\ride-windows-amd64.exe`, then `.\ride-windows-amd64.exe`.
- On Linux, run `sha256sum ride-linux-amd64`, then `chmod +x ride-linux-amd64` and `./ride-linux-amd64`.

The launcher serves the same ride on loopback. Keep the terminal open while riding. Press Ctrl+C to stop it. Choose the hosted ride if you prefer to avoid unsigned downloads.

## Build from source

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

`scripts/ride-lab.sh web` exports just the web bundle. The default **Demo replay** uses a 10 Hz trace from `Ride.advance`. The client interpolates route position and joint poses in real time. See [Export.swift](Export.swift) for the OB02 scene. A compressed resident mesh contains the horizon and rider. The client fetches the road in 100 m blocks, reuses five road buffers and translates the first blocks across the lap seam. The replay stops after one lap. Lighting, shadows and rider motion are simplified.

The **Simulated ride** build accepts a power slider. Follow the [physics build instructions](physics/README.md), then run `OPENBALLERN_PHYSICS_WASM=.build/portable-physics/physics.wasm scripts/ride-lab.sh`. It uses an 84 kg reference setup, standard air and a fixed 85 rpm while applying power. The browser calls `speed(previousMps, wheelWatts, gradePercent, seconds)` then `meters()` for the step distance. Cadence is synthetic. This only exercises the road integrator.

After an export, `scripts/ride-lab.sh desktop` rebuilds the launchers using Go and the staged web directory, independent of Xcode. Only the listed assets enter the Go embed directory. The Mac app is independent. For a server package, run `OPENBALLERN_RIDE_BUNDLE="$PWD/dist/ride-lab/web" GOARCH=amd64 scripts/package-server.sh` with that exact tested bundle. Without a staged bundle the packager runs the web export on macOS, using the replay unless `OPENBALLERN_PHYSICS_WASM` is set.

### Verification

- `scripts/ride-lab.sh` runs the Go tests and exercises the local launcher's HTTP handler. Cross-compilation alone doesn't verify either target runtime.
- With Playwright resolvable by Node and Chrome installed, run `scripts/heavy -- node scripts/ride-lab-smoke.cjs`. It starts the local launcher, checks actual geometry pixels, motion, controls, a narrow viewport and the WebGL-unavailable state. Set `RIDE_FULL_LAP=1` for a local render check of all 80 blocks, the lap seam and GPU buffer count. Use `RIDE_URL` to check a mounted ride instead of starting the launcher. Use `RIDE_BROWSER=webkit` or `RIDE_BROWSER=firefox` for additional installed Playwright engines. Set `RIDE_CAPTURE` to a PNG path for a screenshot and `RIDE_METRICS=1` for frame intervals and initial asset sizes.
- For an existing Windows OpenSSH build host with the default cmd.exe shell, SFTP and Ubuntu under WSL, first verify `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes YOUR_ALIAS hostname`. Then run `scripts/ride-lab-box.sh YOUR_ALIAS`. It transfers only the two dev launchers into a unique directory, runs each with `-check` and cleans up. Keep SSH aliases, keys and LAN details outside the repository. No SDK, persistent runner or Windows Go installation is required.
- The box check covers startup and embedded file serving. Verify real GPU drivers, default browser launch, audio and physical BLE separately in interactive Windows and Linux sessions. WSL is useful for a Linux executable check. It cannot certify a native Linux desktop.

## Route to a full client

The alpha implements the scalar physics, one streaming course and a standalone website ride. The remaining work includes the following milestones.

| Stage | Change | Evidence before expanding |
| --- | --- | --- |
| 1. Portable simulation | Use [Swift WebAssembly](https://www.swift.org/documentation/articles/wasm-getting-started.html) for the scalar physics. Separate telemetry, time, route samples and settings from app services. Pull in cadence, laps, intervals, drafting and recording incrementally. | Run identical traces against native Swift and Wasm. Start with the [reference tests](../Tests/OpenZwiftTests/RoadPhysicsTests.swift), then cover coasting, stops, pause/resume, stale samples, splits and finish times. |
| 2. One complete world | Stream versioned mesh blocks ahead of the rider, reuse a bounded GPU buffer pool and cache by course and asset version. Split scenery, bike, rider and animation assets. Keep [WorldMesh](../Sources/OpenZwift/Scene/WorldMesh.swift) as the export boundary while the designs change. | Ride a complete 8 km Azure Coast lap and cross the seam without a stall. Measure frame times, memory, cold load and download size on integrated GPUs before exporting all eight worlds. Test context loss and offline restart. |
| 3. Website ride | Reuse the site's account, setup, workout and garage UI where available. Add browser-local saves and FIT/GPX file import and export. Request audio, microphone and gamepad capabilities only when used. | Check desktop Chrome, Edge, Firefox and Safari, keyboard/touch, tab suspension, save recovery and a useful fallback. Existing landing, account and download routes keep working without the bundle. |
| 4. Online parity | Reuse the [Go protocol](../Multiplayer.md) and server authority. Add browser session support as described below, then group ride, reconnection, presence and optional voice. | A Mac and a browser can join the same demo room, reconnect without duplicate riders, revoke access and end the ride. Demo data stays out of ranked results. |
| 5. Device adapters | Keep [packet parsing](../Sources/OpenZwift/Devices/BikePackets.swift) and [trainer policy](../Sources/OpenZwift/Devices/TrainerControl.swift) separate from the transports. Start read-only. Use native adapters if the browser lacks a reliable transport. | Test fake sensors first, then physical power, cadence, heart rate and shifting. Require physical verification of control acquisition, minimum load, stale cadence, failed writes, disconnect, pause and release on each platform before enabling resistance. |
| 6. Desktop distribution | Evaluate an embedded browser window with a narrow native device bridge against the current browser launchers. Add per-user storage, audio, update and installer work only after choosing the host. | Clean Windows and Linux installations, no developer tools, repeatable offline rides, no orphan service, and verified uninstall. Treat signing, installers, downloads and deployment as separate release work. |

### Boundaries worth keeping

- **Website.** [Server/site.go](../Server/site.go) explicitly permits selected pages and asset types. Keep the dedicated route and exact manifest for the ride assets, including binary geometry and `application/wasm`. Update [server packaging](../scripts/package-server.sh) and test isolation and MIME types together. Scope [`wasm-unsafe-eval`](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Content-Security-Policy/script-src) to the ride document when needed. Keep the rest of the site's policy unchanged. No general file server or directory listing.
- **Sessions.** The current ride upgrade is authenticated and [socket.go](../Server/socket.go) limits query parameters. The [browser WebSocket constructor](https://developer.mozilla.org/en-US/docs/Web/API/WebSocket/WebSocket) accepts a URL and subprotocols without arbitrary authorization headers. Design a same-origin, session-bound upgrade with explicit origin checks and revocation tests. Keep long-lived credentials out of URLs and preserve the native handshake.
- **Devices.** [Web Bluetooth](https://developer.mozilla.org/en-US/docs/Web/API/Web_Bluetooth_API) has limited browser support. Offer demo mode universally. Prototype [Windows GATT](https://learn.microsoft.com/en-us/windows/apps/develop/devices-sensors/gatt-client) and [Linux BlueZ](https://bluez.readthedocs.io/en/latest/gatt-api/) behind a typed adapter. Give one process ownership of trainer control and a release path independent of frame rate. The present loopback host serves assets only.
- **Maps.** Keep Apple's Real view Mac-only. Carry GPX distance, elevation and grade into Game mode first, with offline terrain. Add optional public scenery and free roam later with attribution, provider limits and user consent. Hide the Real switch on unsupported clients. Keep imported tracks local unless the rider explicitly shares them.
