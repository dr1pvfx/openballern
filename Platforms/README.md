# Windows, Linux and browser rides

The hosted ride and both desktop launchers share [one WebGL 2 client](web/ride.js). The Swift and Metal apps on Mac and [iPad](iPad/README.md) supply the world geometry, bikes and training definitions at export time.

## Ride from this checkout

The instructions below describe source builds. The [Alpha Stage 2 downloads](#alpha-stage-2) contain the earlier single-course preview.

1. Open the ride, then select the course name in the upper right or press **M**. Choose one of the eight worlds and set FTP and weight. Under **Garage**, select one of 14 club bikes and a jersey color. Each bike has its own mesh, pedal motion and wheel radius. The portable speed model uses a common 9 kg bike.
2. Select **Free ride**, one of six workouts, a ramp protocol, the 20-minute test, **Build a workout** or **One-lap replay**. The builder accepts up to 100 intervals in watts or percent of FTP. Check the target graph and choose **Start new ride**. Changes apply to the next ride. Returning from setup leaves the current ride paused.
3. Watch the elevation profile, grade and distance to the sprint. Each lap has a timed section from 250 to 450 m. Pausing mid-sprint cancels that attempt. **Finish** shows time, distance, ascent, power, work, lap splits and best sprint. Export CSV before starting another ride. The CSV uses the native one-second sample format.
4. To ride with measured power, use **Connect bike** in a [browser with Web Bluetooth](https://developer.mozilla.org/en-US/docs/Web/API/Bluetooth/requestDevice) over HTTPS or loopback. Select a bike advertising FTMS Indoor Bike Data. Wait for fresh power and cadence, then start a new ride. **Read only** means the bike sets its own resistance. The app displays targets, records heart rate if supplied by the bike and pauses after three seconds without fresh power or cadence. Reconnect in setup if needed, go back and press **Play**. Finish to disconnect and export a coordinate-free virtual cycling FIT file.

| Key | Action |
| --- | --- |
| M or R | Pause and open setup |
| Space | Play or pause when focus is on the ride |
| C or H | Cycle through four cameras or hide the HUD. Tap the road to restore it. |
| W or S | Change simulated effort by 10 W |
| + or −, up or down | Shift one of 24 simulated gears, change a free ERG target by 5 W or scale a workout by 5 percentage points |
| E | Toggle simulated free-ride ERG. The initial setting is 60% of FTP rounded to 5 W. |
| N or F | Skip a workout interval or finish the ride |

### Hosted features

Use the matching server and open `/ride/`. The standalone launchers keep their loopback connection offline.

- **Use companion setup** reads your signed-in FTP, weight, preferred built-in world, matching bike, jersey color and saved workouts into the tab. Reload to clear the imported settings.
- **Ride together** joins the public world or a shared room code. It shows nearby riders and supports cheering and hiding riders. Joining replaces another active ride on the same account. [All web rides are unranked](../Multiplayer.md#live-rides). Riders on Mac and iPad can join the same world and room.
- **Save to Companion** asks before sending the summary, FIT and CSV for a measured ride to your signed-in history. Heart rate can be present in both files. Demo rides stay out of history. Export files before closing the page or switching rides.

### Remaining differences

The portable clients do not control resistance, apply FTP estimates, import GPX, provide free roam, simulate traffic or drafting, or support voice and video. Garage customization covers the club model and jersey color. Other riders use the local bike geometry and their own jersey colors. There is no local career, automatic recovery, persistent workout editor or offline account sync. Sensor tests use simulated packets. Check actual device and browser compatibility before relying on a bike connection.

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

`scripts/ride-lab.sh web` exports only the web bundle. [Export.swift](Export.swift) writes a deterministic catalog, eight OB03 courses, 14 OBK1 rider meshes with animation poses and 1,000 compressed road blocks. The selected horizon and rider share one GPU buffer. Five more buffers stream the current road, with an offset across lap boundaries. The optional one-lap replay interpolates a 10 Hz trace produced by native `Ride.advance`.

Free rides and workouts run without a separate SDK. To use Swift WebAssembly for the reference 75 kg rider, follow the [physics instructions](physics/README.md) and run `OPENBALLERN_PHYSICS_WASM=.build/portable-physics/physics.wasm scripts/ride-lab.sh`. Other rider weights and builds without the module use the standard-air JavaScript implementation of `RoadLoad.step`. The test suite compares a one-hour power trace against the Swift module when supplied.

After an export, `scripts/ride-lab.sh desktop` rebuilds the launchers using Go and the staged web directory, independent of Xcode. Only the listed assets enter the Go embed directory. The Mac app is independent. For a server package, run `OPENBALLERN_RIDE_BUNDLE="$PWD/dist/ride-lab/web" GOARCH=amd64 scripts/package-server.sh` with that exact tested bundle. Without a staged bundle the packager runs the web export on macOS, using JavaScript physics unless `OPENBALLERN_PHYSICS_WASM` is set.

### Verification

- With Node 23 or newer, run `scripts/heavy -- node scripts/ride-session-tests.mjs` after export. Set `OPENBALLERN_PHYSICS_WASM` for the additional Swift comparison.
- Against a disposable loopback server serving the packaged website with no mail provider, run `scripts/heavy -- node scripts/ride-room-smoke.cjs http://127.0.0.1:PORT` using its actual port. This creates two test accounts, exercises the room and uploads a synthetic sensor recording to a test library. Never point it at a live server.

- `scripts/ride-lab.sh` runs the Go tests and exercises the local launcher's HTTP handler. Cross-compilation alone doesn't verify either target runtime.
- With Playwright resolvable by Node and Chrome installed, run `scripts/heavy -- node scripts/ride-lab-smoke.cjs`. It starts the local launcher, checks actual geometry pixels, motion, controls, a narrow viewport and the WebGL-unavailable state. Set `RIDE_FULL_LAP=1` for a local render check of all 1,000 blocks, the eight lap seams and GPU buffer count. Use `RIDE_URL` to check a mounted ride instead of starting the launcher. Use `RIDE_BROWSER=webkit` or `RIDE_BROWSER=firefox` for additional installed Playwright engines. Set `RIDE_CAPTURE` to a PNG path for a screenshot and `RIDE_METRICS=1` for frame intervals and initial asset sizes.
- For an existing Windows OpenSSH build host with the default cmd.exe shell, SFTP and Ubuntu under WSL, first verify `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes YOUR_ALIAS hostname`. Then run `scripts/ride-lab-box.sh YOUR_ALIAS`. It transfers only the two dev launchers into a unique directory, runs each with `-check` and cleans up. Keep SSH aliases, keys and LAN details outside the repository. No SDK, persistent runner or Windows Go installation is required.
- The box check covers startup and embedded file serving. Verify real GPU drivers, default browser launch, audio and physical BLE separately in interactive Windows and Linux sessions. WSL is useful for a Linux executable check. It cannot certify a native Linux desktop.

## Development boundaries

- Keep [the server manifest](../Server/site.go), [asset staging](../deploy/stage-ride.sh) and the [offline checker](launcher/main.go) in sync. Only the ride document can compile WebAssembly. Avoid directory serving and keep the rest of the site's policy unchanged.
- Keep the browser session bound to the server origin and current account. Test revocation and native interoperability together. Private history and sensor data stay outside room messages except for the explicitly shared power and cadence.
- Test physical power, cadence, heart rate and shifting on each platform. Any future resistance implementation needs independent checks for acquisition, minimum load, stale input, write failure, disconnect, pause and release.
