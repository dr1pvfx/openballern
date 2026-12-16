# Windows, Linux and browser rides

The hosted ride and both desktop launchers share [one WebGL 2 client](web/ride.js). The Swift and Metal apps on Mac and [iPad](iPad/README.md) supply the world geometry, bikes and training definitions at export time.

## Ride from this checkout

The instructions below describe source builds. The [Alpha Stage 2 downloads](#alpha-stage-2) contain the earlier single-course preview.

1. Open the ride, then select the course name in the upper right or press **M**. Choose one of the eight worlds and set FTP and weight. Under **Garage**, select one of 14 club bikes and a jersey color. Each bike has its own mesh, pedal motion and wheel radius. Customize frame paint or change bike mass, drag area and rolling resistance in the road settings. Turn on traffic for pacers and passing cars. Enable bike and wind sounds for speed, coasting and gear feedback. The strongest aligned wake reduces drag. Drafting and group pacing switch off during tests and from 50 m before a sprint until its finish.
2. Select **Free ride**, one of six workouts, a ramp protocol, the 20-minute test, **Build a workout** or **One-lap replay**. The builder accepts up to 100 intervals in watts or percent of FTP. Check the target graph and choose **Start new ride**. Changes apply to the next ride. Returning from setup leaves the current ride paused.
3. Watch the elevation profile, grade and distance to the sprint. Each lap has a timed section from 250 to 450 m. Pausing mid-sprint cancels that attempt. **Finish** shows time, distance, ascent, power, work, lap splits and best sprint. Export CSV before starting another ride. The CSV uses the native one-second sample format.
4. Choose **Import GPX** for a point-to-point course with elevation, or **Free roam** for the offline street grid. Hold **A** or **D** to steer and **B** to brake, or use the on-screen controls. Under **Atlas routes and real streets**, load a featured GPX or enter a virtual start for one street tile. The request discloses the tile address to the server. No location permission is requested. Atlas checks the downloaded tile checksum and falls back to reviewed Game tiles on a missing cell.
5. Under **My rides and recovery**, opt into saving measured activity on this device. The setting is shared by people using this browser profile or desktop OS account. Recorded distance earns levels. A personal-best lap ghost is available on built-in loops. The latest 100 summaries, lifetime totals and one active recording are kept locally. Every 15 riding seconds and on manual pause, the recovery copy includes sensor readings such as heart rate. Reconnect your bike before selecting **Resume**. Reimport a matching GPX if needed. Atlas street rides have no recovery copy. Local storage can fill up, so export important rides. **Clear device library** also deletes workouts saved with **Save on device**.

### Measured rides

Use **Connect bike** in a [browser with Web Bluetooth](https://developer.mozilla.org/en-US/docs/Web/API/Bluetooth/requestDevice) over HTTPS or loopback. Select a bike advertising FTMS Indoor Bike Data. Wait for fresh power and cadence, then start a ride. The default is read-only. The ride pauses after three seconds without fresh power or cadence. Heart rate is recorded if supplied by the bike or an optional separate monitor. Select **Pair heart rate** after connecting a bike. Finish to disconnect and export a coordinate-free FIT file. Continuous measured tests can estimate FTP from 75% of the best ramp minute after warm-up or 95% of the full 20-minute effort. Applying it changes the next setup locally.

**Experimental trainer control** requires a separate confirmation during a measured ride and a trainer with FTMS control indications and machine status. Keep the physical stop accessible. Start easy. Pause, finish, hidden tabs and stale signals trigger release. If a command fails or times out the client disconnects. Check resistance directly before continuing. Browser suspension or a broken connection can prevent a release command from reaching the device. Control must be enabled again after a pause. Only simulations have been tested.

| Key | Action |
| --- | --- |
| M or R | Pause and open setup |
| Space | Play or pause when focus is on the ride |
| C or H | Cycle through four cameras or hide the HUD. Tap the road to restore it. |
| W or S | Change simulated effort by 10 W |
| + or −, up or down | Shift one of 24 simulated gears, change a free ERG target by 5 W or scale a workout by 5 percentage points |
| E | Toggle simulated free-ride ERG. The initial setting is 60% of FTP rounded to 5 W. |
| N or F | Skip a workout interval or finish the ride |

### Multiplayer and Companion on Windows, Linux and WebGL

Open `/ride/` on the matching server or run the development launcher. Offline play uses the embedded files. **Ride together** and **Use companion setup** let you sign in with your openballern account. The launcher connects to `https://ballern.finn.wtf` for online actions and holds the session in memory. Keep the launch URL private. Sign out from **Ride together** before sharing your device. Closing the launcher clears its session from memory. It does not revoke sessions on other devices.

- **Friends and scheduled rides** lets you send or accept requests, plan a ride, respond to invitations and join a matching course. **Stay together** enables group pacing. **Show this ride to friends** opts into presence sharing. To join a GPX room, load the same directional track first. The fingerprint can identify a known course.
- **Join nearby media** appears in an active room when the server offers LiveKit. Listen first, hold **T** to talk or toggle **Camera**. Nearby riders must opt in and be within 50 m. Pause to leave media. Hiding a rider ends your media session. Media runs independently of the sensor connection.
- After setup import, select a Companion route in the route picker or a saved workout under **Ride mode**. **Save to Companion** in the workout builder creates a new workout.

- **Use companion setup** reads your signed-in FTP, weight, preferred built-in world, matching bike, jersey color and saved workouts into the tab. Reload to clear imported settings.
- **Ride together** joins the public world or a shared room code. It shows nearby riders and supports cheering and hiding riders. Joining replaces another active ride on the same account. [All web rides are unranked](../Multiplayer.md#live-rides). Riders on Mac and iPad can join the same world and room.
- **Save to Companion** asks before sending the summary, FIT and CSV for a measured ride to your signed-in history. Heart rate can be present in both files. Demo rides stay out of history. Export files before closing the page or switching rides.

### Remaining differences

The clients use WebGL and browser device APIs. Remaining native features include photogrammetry and ULTRA, continuous cross-tile roaming, real weather, detailed component and body fitting, custom prints, the full career and rewards library, independent power meters, trainer calibration, advanced shifting and the full native audio mix. Nearby peers share your selected bike geometry. GPX follows the track over generated scenery. Atlas streets cover one tile at a time. Mobile browser support varies. Test real devices, graphics drivers and Bluetooth capabilities separately.

## Alpha Stage 2

[Ride Azure Coast in a browser](https://ballern.finn.wtf/ride/) with WebGL 2, WebAssembly and gzip streaming support. Use the slider to set simulated power. Change camera with C, pause or play with Space and restart with the circular arrow. Reduced motion starts paused. The 8 km course loops automatically. This preview has no account, hardware control, online rooms, ride saves or map requests.

For offline use download the unsigned [Windows x64 launcher](https://github.com/dr1pvfx/openballern/releases/download/v0.2.0-alpha.1/ride-windows-amd64.exe) or [Linux x64 launcher](https://github.com/dr1pvfx/openballern/releases/download/v0.2.0-alpha.1/ride-linux-amd64) and [SHA256SUMS](https://github.com/dr1pvfx/openballern/releases/download/v0.2.0-alpha.1/SHA256SUMS). Compare the matching digest before running. Windows Device Guard blocked the unsigned executable on our test host. If your device blocks the launcher, use the [hosted ride](https://ballern.finn.wtf/ride/).

- In Windows PowerShell, run `Get-FileHash .\ride-windows-amd64.exe`, then `.\ride-windows-amd64.exe`.
- On Linux, run `sha256sum ride-linux-amd64`, then `chmod +x ride-linux-amd64` and `./ride-linux-amd64`.

The launcher serves the same ride on loopback. Keep the terminal open while riding. Press Ctrl+C to stop it. Choose the hosted ride if you prefer to avoid unsigned downloads.

## Build from source

Use the project's Swift/Xcode setup and Go 1.22 or later on a Mac. The first export downloads the pinned LiveKit JavaScript distribution and verifies SHA-256. The bundle includes its Apache license. The SDK loads only after media opt-in. From the repository root run

```sh
scripts/ride-lab.sh
dist/ride-lab/ride-local
```

The launcher opens the default browser on a random loopback port. Keep the process running while riding and press Ctrl+C in the terminal to stop it. Use `-no-open` to print the private URL or `-check` to check the embedded files over loopback and exit.

| Output in `dist/ride-lab/` | Purpose |
| --- | --- |
| `web/` | Static bundle with relative URLs. Serve over HTTP(S) with a trailing slash. |
| `ride-windows-amd64.exe` | Unsigned Windows x64 development launcher |
| `ride-linux-amd64` | Linux x64 development launcher, uses `xdg-open` |
| `ride-local` | Host build for local testing |

`scripts/ride-lab.sh web` exports only the web bundle. [Export.swift](Export.swift) writes a deterministic catalog, eight OB03 courses, 14 OBK1 rider meshes with animation poses and 1,000 compressed road blocks. The selected horizon and rider share one GPU buffer. Five more buffers stream the current road, with an offset across lap boundaries. The optional one-lap replay interpolates a 10 Hz trace produced by native `Ride.advance`.

Free rides and workouts run without a separate SDK. To use Swift WebAssembly for the reference 75 kg rider, follow the [physics instructions](physics/README.md) and run `OPENBALLERN_PHYSICS_WASM=.build/portable-physics/physics.wasm scripts/ride-lab.sh`. Other rider weights and builds without the module use the standard-air JavaScript implementation of `RoadLoad.step`. The test suite compares a one-hour power trace against the Swift module when supplied.

After an export, `scripts/ride-lab.sh desktop` rebuilds the launchers using Go and the staged web directory, independent of Xcode. Only the listed assets enter the Go embed directory. The Mac app is independent. For a server package, run `OPENBALLERN_RIDE_BUNDLE="$PWD/dist/ride-lab/web" GOARCH=amd64 scripts/package-server.sh` with that exact tested bundle. Without a staged bundle the packager runs the web export on macOS, using JavaScript physics unless `OPENBALLERN_PHYSICS_WASM` is set.

### Verification

- With Node 23 or newer, run `scripts/heavy -- node scripts/ride-session-tests.mjs` after export. Set `OPENBALLERN_PHYSICS_WASM` for the additional Swift comparison.
- Against a disposable loopback server serving the packaged website with no mail provider, run `scripts/heavy -- node scripts/ride-room-smoke.cjs http://127.0.0.1:PORT` using its actual port. This creates two test accounts, exercises the room and uploads a synthetic sensor recording to a test library. Never point it at a live server. Set `RIDE_DESKTOP=1` for two independent launcher processes and a hosted browser in one room. Set `RIDE_MEDIA=1` with a disposable LiveKit server for synthetic microphone and camera coverage. The launcher's `-test-port` flag only accepts a loopback port and uses temporary storage. Use test accounts only.

- `scripts/ride-lab.sh` runs the Go tests and exercises the local launcher's HTTP handler. Cross-compilation alone doesn't verify either target runtime.
- With Playwright resolvable by Node and Chrome installed, run `scripts/heavy -- node scripts/ride-lab-smoke.cjs`. It starts the local launcher, checks actual geometry pixels, motion, controls, a narrow viewport and the WebGL-unavailable state. Set `RIDE_FULL_LAP=1` for a local render check of all 1,000 blocks, the eight lap seams and GPU buffer count. Use `RIDE_URL` to check a mounted ride instead of starting the launcher. Use `RIDE_BROWSER=webkit` or `RIDE_BROWSER=firefox` for additional installed Playwright engines. Set `RIDE_CAPTURE` to a PNG path for a screenshot and `RIDE_METRICS=1` for frame intervals and initial asset sizes.
- For an existing Windows OpenSSH build host with the default cmd.exe shell, SFTP and Ubuntu under WSL, first verify `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes YOUR_ALIAS hostname`. Then run `scripts/ride-lab-box.sh YOUR_ALIAS`. It transfers only the two dev launchers into a unique directory, runs each with `-check` and cleans up. Keep SSH aliases, keys and LAN details outside the repository. No SDK, persistent runner or Windows Go installation is required.
- The box check covers startup and embedded file serving. Verify real GPU drivers, default browser launch, audio and physical BLE separately in interactive Windows and Linux sessions. WSL is useful for a Linux executable check. It cannot certify a native Linux desktop.

## Development boundaries

- Keep [the server manifest](../Server/site.go), [asset staging](../deploy/stage-ride.sh) and the [offline checker](launcher/main.go) in sync. Only the ride document can compile WebAssembly. Avoid directory serving and keep the rest of the site's policy unchanged.
- Keep the browser session bound to the server origin and current account. Test revocation and native interoperability together. Private history and sensor data stay outside room messages except for the explicitly shared power and cadence.
- Test physical power, cadence, heart rate and shifting on each platform. Every resistance change needs independent checks for acquisition, minimum load, stale input, write failure, disconnect, pause and release.
