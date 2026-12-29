# Windows, Linux and browser rides

The hosted ride and both desktop launchers share [one WebGL 2 client](web/ride.js). The Swift and Metal apps on Mac and [iPad](iPad/README.md) supply the world geometry, bikes and training definitions at export time.

We don’t build or test the iPad app. To compile it yourself, follow the [iPad self-build guide](iPad/README.md#install-on-your-own-ipad).

## Ride from this checkout

Choose **Sign in** to load your Companion profile, bike and workouts, or **Continue offline** to open setup without checking your account. Signed-in live rides appear on the public map automatically. Replays stay offline. In **Ride setup**, connect a bike or power meter with fresh power and cadence readings to start riding. Without hardware, choose **One-lap replay** on a built-in world to watch a recorded lap.

The original [Alpha Stage 2 downloads](#alpha-stage-2) open on a simulated ride. For those builds, select the course name in the upper right or press **M** to open setup.

1. Choose one of 186 courses and set FTP and weight. **Grand Prix** has [the full Nordschleife and 160 championship layouts](../GrandPrix.md). Search by country, venue or season, then select the configuration you want to ride. **Track → Glenmore Velodrome** opens a traffic-free 400 m outdoor oval with 29° banks. For base miles, **Flat · 0%** offers four straight roads and four with bends. Under **Garage**, select one of 14 club bikes and a jersey color. Each bike has its own mesh, pedal motion and wheel radius. Use a preset fit or enter height, weight and optional body fat. The Garage solves the pedal stroke and adjusts the saddle and body proportions. Add a name or number and place a PNG up to 2048 × 2048 and 4 MiB on the chest, back or both. Other riders see your jersey color. Customize frame paint or change bike mass, drag area and rolling resistance in the road settings. Turn on traffic for pacers, passing cars and parked scooters and cars. A timed button appears as you approach a parked vehicle. Enable ride alerts for sprint starts and changing workout targets. Traffic horns have a separate volume control. The strongest aligned wake reduces drag. Drafting and group pacing switch off during tests and from 50 m before a sprint until its finish.
2. Select **Free ride**, the [workout library or winter plan](../Workouts.md), a quick preset, a ramp protocol, the 20-minute test, **Build a workout** or **One-lap replay**. The builder accepts up to 100 intervals in watts or percent of FTP. Check the target graph and start your ride. Changes apply to the next ride. Returning from setup leaves the current ride paused.
3. Watch the elevation profile, grade and distance to the sprint. The flying 200 m runs from 200 m to the finish on the oval and from 250 to 450 m on road courses. Pausing mid-sprint cancels that attempt. **Finish** shows time, distance, ascent, power, work, lap splits and best sprint. Export CSV before starting another ride. The CSV uses the native one-second sample format.
4. Choose **Import GPX** for a course up to 32 MiB, pick Hamburg or one of the five [RSVE routes](../Resources/RSVE/Tracks/README.md), or choose **Free roam** for the virtual grid. Point-to-point routes default to **Out & back**. Clear it to finish at the far end. **Reverse** starts at the other end. Direction and return settings apply to Companion and Strava routes too. Steer with **A / D**, left and right arrows, touch or the left stick or D-pad of a standard gamepad. Brake with **X**, **B**, touch or either trigger. Centre the controller after a pause. Hold the brake at a stop and steer to pivot. Under **Atlas routes and real streets**, load a featured GPX, pick Hamburg, Berlin or Amsterdam, enter virtual coordinates or select **Use GPX start**. Set a preferred compass direction and choose **Load streets**. The nearest street must be within 260 m. Nearby tiles stream as you ride. The server sees the requested tile addresses. No device location permission is requested. The map shows north up, your recent trail and nearby room markers. Tap it or press **V** to cycle through four zoom levels. On fixed routes, press **V** or select **Route map** to see the full course and rider positions. Steering overrides gentle road alignment. If both Atlas and reviewed Game coverage run out, turn back or wait for a retry.
5. Under **My rides and recovery**, opt into saving measured activity on this device. Add and select up to 12 local riders to keep looks, trainer settings, workouts and recorded activity separate. Switching riders reloads the app and keeps the current online login. Anyone using the same browser profile or desktop OS account can access these records. Recorded distance earns levels. **Badges, missions and records** shows your progress toward 25 badges and six weekly or monthly missions. XP applies to measured rides recorded with this build. A personal-best lap ghost is available on built-in loops. The latest 100 summaries, lifetime totals and one active recording are kept locally. Every 15 riding seconds and on manual pause, the recovery copy includes sensor readings such as heart rate. Reconnect your bike before selecting **Resume**. Reimport a matching GPX if needed. Atlas street rides have no recovery copy. Local storage can fill up, so export important rides. **Clear this rider’s library** also deletes workouts saved with **Save on device**.

### Real scenery and conditions

If traffic is enabled, choose **Report close pass** in the 12 seconds after an overtake. Each report earns 5 XP on measured rides. This is a local game action.

**Live weather** is optional on GPS courses and Atlas streets. It sends the virtual position rounded to two decimal places to Open-Meteo without account cookies. Temperature, pressure, wind direction, rain and snow affect simulated resistance. The trainer keeps its separate load settings. Conditions refresh about every 15 minutes or after another 5 km. A failed request uses a recent reading or calm air.

### Re-ride an outdoor activity

On a compatible server, connect Strava with activity access in Companion under **Connections**. In ride setup choose **Re-ride a Strava activity → Browse rides**. Select a ride and choose **Save and load route**. Confirm to save the coordinates and elevation as a private route and load it for riding. Use **Older rides** to page back. The server connection excludes private activities and hidden sections. You can also import your own GPX.

### Graphics and ride data

- The HUD and ride results show estimated calories (kcal) from your power over time, assuming 22% cycling efficiency. Work (kJ) shows the mechanical energy you delivered to the bike.
- The ride panel plots power by FTP zone with a dashed FTP marker and an optional heart-rate line. The time window grows from 30 seconds to 60 seconds and then three minutes. Averages ignore missing pulse readings. The chart hides in small windows. On a desktop, moving the pointer or using the keyboard reveals idle controls. Select **Keep ride controls visible** to pin them. Steering stays available throughout free roam.

### Garage and saved streets

- Open **3D preview** to rotate the rider, adjust camera distance and watch the pedal stroke. The five preset sizes use exported poses. **Fit rider and saddle to my measurements** solves hip, knee, ankle, shoulder and elbow positions across 96 phases. The designer uses the same component meshes for previews and rides.
- Choose a reward bike or a club frame, then open **Designer** to change the kit, face, hair, eyewear, frame details, wheels, drivetrain, contact points and accessories. Changing an individual bike part switches to a custom build. A replacement wheelset clears individual wheel choices. Use **Component colors** for paint overrides and **Print layout** for separate chest and back names, lettering, number, backing and PNG placement.
- **Garage → Speed preset** defaults to **Virtual Racing**. It reduces the effect of rider size on drag and uses road-tyre rolling resistance on pavement (0.004). **Realistic** uses the full rider silhouette and equipment estimates. Both follow your selected tyres on hardpack and loose ground. For measured custom builds from Companion, the tyre selection supplies the tread and the measurement supplies the width. The default tread is smooth. Novelty bikes retain their minimum drag and rolling resistance. The preset is saved per local rider.
- Automatic posture follows the bars. Pick where the meter measures power to avoid counting drivetrain losses twice. Under **Road, traffic and drafting**, enter individual calibration values or clear a field to restore its estimate. Turning off **Use build physics** selects the manual defaults of 9 kg, 0.32 m² and 0.004 for uncalibrated values. The model freezes at ride start.
- Save up to 24 named looks per rider. Reselect PNG files after reloading. Under **My rides and recovery**, enable local saving for measured rides. **Badges, missions and records → Level rewards** lists unlocks through level 100 including 26 catalogue bikes. A saved ride shows new records and newly available items. Component colors are optional in rooms. Personal measurements and prints stay private.

- Under **Atlas routes and real streets**, enter a virtual start and choose **Download area**. This requests up to nine neighboring tiles, including the center. Keep the resulting `.obarea` private because it contains your virtual coordinates. **Open area** verifies tile checksums and uses only the included streets, keeping source credits. Turn back at coverage boundaries. **Load streets** starts a new online route. Opening a local area still requires the app assets. Launchers include those assets. Weather is optional. Signed-in rides share your virtual position even on a downloaded area.

### Measured rides

Use **Connect bike** in a [browser with Web Bluetooth](https://developer.mozilla.org/en-US/docs/Web/API/Bluetooth/requestDevice) over HTTPS or loopback. Select a bike advertising FTMS Indoor Bike Data. Alternatively use **Connect power meter** for Cycling Power Measurement. If the meter lacks crank cadence, choose **Pair cadence** for a separate CSC sensor. Independent power meters are read-only. Wait for fresh power and cadence, then start a ride. The default is read-only. The ride pauses after three seconds without fresh power or cadence. Heart rate is recorded if supplied by the bike or an optional separate monitor. Select **Pair heart rate** after connecting a bike. Finish to disconnect and export a FIT file. Clear **Include simulated route, start and finish in FIT** to download a map-free file. Companion backups omit coordinates. See [Virtual rides and Strava maps](../FIT.md). Continuous measured tests can estimate FTP from 75% of the best ramp minute after warm-up or 95% of the full 20-minute effort. Applying it changes the next setup locally.

**Click controller** pairs a dedicated v1 or right pod, or a v2 pair through the left pod. Choose the mode before connecting. Pair the trainer separately. Use + and − or right-pod B to shift. The paired arrows steer in free roam. Push-to-talk needs both the controller checkbox and an active nearby media session. Hold both v1 buttons together or v2 A. A lost focus, disconnect or invalid keypad event releases active input. Web Bluetooth availability depends on the browser and OS.

With trainer control enabled, sustained high power at steady cadence can trigger one repeat of the acknowledged ERG target. Low power, stale samples and a cadence drop do not trigger this retry. If drift continues, **ERG off target** appears. The retry resets after sustained tracking or a target change.

**Trainer shifting** lets you preview the flat-road load, adjust the gear curve or tune individual gears for the next ride. Save a named profile for each trainer and select **Load settings** before a new ride. Profiles are local to the selected rider. The app uses a local hash of the browser’s Bluetooth identifier to suggest a matching profile. The launcher’s random port can change this identifier between sessions. Disconnecting resets the draft. Gear 1 always unloads.

**Measure my shifts** observes a controlled free ride. Wait for steady cadence, shift one gear manually and hold cadence until the result appears. Rate the shift. The sampler compares two steady windows of at least three seconds each, rejects stale or changing loads and times the last acknowledged request. Results stay in the current connection. It issues no commands of its own.

**Experimental trainer control** requires a separate confirmation during a measured ride and a trainer with FTMS control indications and machine status. Keep the physical stop accessible. Start easy. Pause, finish, hidden tabs and stale signals trigger release. If a command fails or times out the client disconnects. Check resistance directly before continuing. Browser suspension or a broken connection can prevent a release command from reaching the device. Control must be enabled again after a pause. Only simulations have been tested.

| Key | Action |
| --- | --- |
| M or R | Pause and open setup |
| Space | Play or pause when focus is on the ride |
| C or H | Cycle through four cameras or hide the HUD. Tap the road to restore it. |
| + or −, up or down | Shift one of 24 simulated gears, change a free ERG target by 5 W or scale a workout by 5 percentage points |
| V | Show the route map or change the free roam zoom level |
| ← or →, A or D | Steer in free roam |
| X or B | Brake in free roam |
| E | Toggle free-ride ERG with trainer control enabled. The initial setting is 60% of FTP rounded to 5 W. |
| N or F | Skip a workout interval or finish the ride |

### Multiplayer and Companion on Windows, Linux and WebGL

Open `/ride/` on the matching server or run the development launcher. Offline play uses the embedded files. **Join public ride** and **Use companion setup** let you sign in with your openballern account. The launcher connects to `https://ballern.finn.wtf` for online actions and holds the session in memory. Keep the launch URL private. Select the rider count and sign out before sharing your device. Closing the launcher clears its session from memory. It does not revoke sessions on other devices.

- Starting a live ride while signed in connects you automatically. Your virtual position stays on the public map while paused or using a group code. Confirmed friends can join you. Scheduled rides stay invite-only. Finish or sign out to stop sharing. Choose **Continue offline** and stay signed out to ride privately.
- Open the rider count to change your group code, set **Stay together** or open **Friends and scheduled rides**. Select **Join** to review your friend’s location in setup. Press **Start ride** to switch. Your odometer starts at zero even if you join halfway through a course.
- GPX rides share a directional fingerprint, virtual coordinates and heading. Joining doesn’t upload the GPX file. If you have the matching track loaded, joining chooses the right direction. Otherwise you can allow nearby street requests and start free roam at your friend’s location. Scheduled GPX rides require the matching track.
- **Atlas streets** uses virtual geographic coordinates. Grid **Free roam** uses grid coordinates and heading. Neither requests the device’s location. Group pace requires two pedaling riders in the same class, heading the same way within 80 m and less than 6 m apart laterally. You steer independently. Braking overrides the assist.
- **Hide** removes a rider from your local view, including their cheers and map marker. **Hidden riders** restores them. The list persists with your local profile. Others can still see you.
- **Join nearby media** appears in an active room when the server offers LiveKit. Listen first, hold **T** to talk or toggle **Camera**. Nearby riders must opt in and be within 50 m. Volume fades between 10 and 50 m. Pause to leave media. Hiding a rider ends your media session. Media runs independently of the sensor connection.
- After setup import, select a Companion route in the route picker. Account workouts appear automatically under **Ride mode** and **My Workouts** while signed in. Choose **Custom** in the workout library to filter for account and device workouts. **Save to Companion** in the workout builder creates a new account workout.

- **Use companion setup** reads your signed-in FTP, weight, preferred built-in world, matching bike, jersey color and saved workouts into the tab. Reload to clear imported settings.
- **Ride together** shows nearby riders and supports cheering and hiding riders. Joining replaces another active ride on the same account. Rides default to unranked. With fresh measured power and cadence on a course, GPX or free roam ride, explicitly choose [the measured class](../Multiplayer.md#live-rides) for each join. This requires a compatible server. **Share my frame paint and component colors** is optional. Uncheck it to withdraw the colors. Riders on Mac and iPad can join the same world and room.
- **Use my Strava auto-upload setting for this ride** follows your linked account’s opt-in on servers with Strava upload support. Sign in and enable it in Connections before starting. Finishing a measured ride with a map sends a Virtual Ride with the openballern credit and link. Clear the checkbox before riding to skip one upload. Replays, offline rides and recovered sessions stay manual. For a file upload use **Copy description** and paste it into Strava.
- **Save to Companion** asks before sending the summary, FIT and CSV for a measured ride to your signed-in history. Heart rate can be present in both files. Replays stay out of history. Export files before closing the page or switching rides.

### Local Windows multiplayer

Run the [Windows SQLite server](../Server/README.md#local-rooms-on-windows) with a staged website and open the ride in two browser profiles. Give each test rider a separate account. Sign in and start the same free-roam mode in both profiles. Check the map before and after setting a group code. For a launcher on this machine, supply `-test-port` with the server's loopback port. A normal launch uses the configured public service for online features. Keep the local server running for the whole test.

### Remaining differences

The portable client uses WebGL 2 and the Mac app uses Metal. The portable client reuses Mac meshes and joint calculations, with approximations for continuous soft-tissue deformation, saddle-post geometry and the combined effects of overlapping component edits. Locked items require local progress to equip. Remote riders share club models and selected colors. Native map library management, MCP control, automatic accessory discovery and some device-specific controls remain Mac features. Shift trials monitor rider-initiated changes. Named profiles require manual selection. Offline packs cover a limited area. GPX and free roam have no timed sprints. Up to four different nearby club bike models load on demand. Others use your mesh as a fallback. Older map-only clients can share Atlas markers. Free roam group pace and proximity media require both riders and the server to support the new position messages. Test real devices, graphics drivers and Bluetooth capabilities separately.

## Alpha Stage 2

[Ride in a browser](https://ballern.finn.wtf/ride/) with WebGL 2 and gzip streaming support. Choose your power source in setup. Change camera with C, pause or play with Space and restart with the circular arrow. Reduced motion starts paused. Use **Ride together** to join a room.

For offline use download the unsigned [Windows x64 launcher](https://github.com/dr1pvfx/openballern/releases/download/v0.2.5-alpha.6/ride-windows-amd64.exe) or [Linux x64 launcher](https://github.com/dr1pvfx/openballern/releases/download/v0.2.5-alpha.6/ride-linux-amd64) and [SHA256SUMS](https://github.com/dr1pvfx/openballern/releases/download/v0.2.5-alpha.6/SHA256SUMS). Compare the matching digest before running. Windows Device Guard blocked the unsigned executable on our test host. If your device blocks the launcher, use the [hosted ride](https://ballern.finn.wtf/ride/).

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

`scripts/ride-lab.sh web` exports only the web bundle. [Export.swift](Export.swift) writes a deterministic catalog, 186 OB03 courses, 70 OBK1 bike and rider combinations with animation poses, 3,004 compressed road blocks and a catalog of level rewards. The designer fetches a shared rider pack and per-frame style packs on demand. Each pack has a little-endian 32-bit JSON length, a UTF-8 index of whole triangle replacements and packed 20-byte vertices. Re-export the packs, rigs, catalog and original meshes together whenever the native geometry or design catalog changes. The selected horizon and rider share one GPU buffer. Five more buffers stream an ordinary road, with an offset across lap boundaries. Glenmore uses four. Grand Prix circuits package their road and surroundings in the resident scene, with an index for drawing nearby sections in the same buffer as the horizon and rider. The optional one-lap replay interpolates a 10 Hz trace produced by native `Ride.advance`.

Free rides and workouts run without a separate SDK. To use Swift WebAssembly for the reference 75 kg rider, follow the [physics instructions](physics/README.md) and run `OPENBALLERN_PHYSICS_WASM=.build/portable-physics/physics.wasm scripts/ride-lab.sh`. Other rider weights and builds without the module use the JavaScript implementation of `RoadLoad.step`. The test suite compares a one-hour power trace against the Swift module when supplied.

After an export, `scripts/ride-lab.sh desktop` rebuilds the launchers using Go and the staged web directory, independent of Xcode. Only the listed assets enter the Go embed directory. The Mac app is independent. For a server package, run `OPENBALLERN_RIDE_BUNDLE="$PWD/dist/ride-lab/web" GOARCH=amd64 scripts/package-server.sh` with that exact tested bundle. Without a staged bundle the packager runs the web export on macOS, using JavaScript physics unless `OPENBALLERN_PHYSICS_WASM` is set.

### Verification

- With Node 23 or newer, run `scripts/heavy -- node scripts/ride-session-tests.mjs` after export. Set `OPENBALLERN_PHYSICS_WASM` for the additional Swift comparison.
- Against a disposable loopback server serving the packaged website with no mail provider, run `scripts/heavy -- node scripts/ride-room-smoke.cjs http://127.0.0.1:PORT` using its actual port. This creates two test accounts, exercises the room and uploads a synthetic sensor recording to a test library. Never point it at a live server. Set `RIDE_DESKTOP=1` for two independent launcher processes and a hosted browser in one room. Set `RIDE_MEDIA=1` with a disposable LiveKit server for synthetic microphone and camera coverage. The launcher's `-test-port` flag only accepts a loopback port and uses temporary storage. Use test accounts only.

- `scripts/ride-lab.sh` runs the Go tests and exercises the local launcher's HTTP handler. Cross-compilation alone doesn't verify either target runtime.
- With Playwright resolvable by Node and Chrome installed, run `scripts/heavy -- node scripts/ride-lab-smoke.cjs`. It starts the local launcher, checks that unpaired rides stay blocked while recorded playback works, then exercises geometry pixels, motion, controls, a narrow viewport and the WebGL-unavailable state. The smoke suites substitute a power source inside Playwright for simulated rides. They restore the original client for Bluetooth checks. Set `RIDE_FULL_LAP=1` for a local render check of all road and circuit sections, the 186 lap seams and GPU buffer count. Use `RIDE_URL` to check a mounted ride instead of starting the launcher. Use `RIDE_BROWSER=webkit` or `RIDE_BROWSER=firefox` for additional installed Playwright engines. Set `RIDE_CAPTURE` or `RIDE_STUDIO_CAPTURE` to a PNG path for a screenshot and `RIDE_METRICS=1` for frame intervals and initial asset sizes.
- For an existing Windows OpenSSH build host with the default cmd.exe shell, SFTP and Ubuntu under WSL, first verify `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes YOUR_ALIAS hostname`. Then run `scripts/ride-lab-box.sh YOUR_ALIAS`. It transfers only the two dev launchers into a unique directory, runs each with `-check` and cleans up. Keep SSH aliases, keys and LAN details outside the repository. No SDK, persistent runner or Windows Go installation is required.
- The box check covers startup and embedded file serving. Verify real GPU drivers, default browser launch, audio and physical BLE separately in interactive Windows and Linux sessions. WSL is useful for a Linux executable check. It cannot certify a native Linux desktop.

## Development boundaries

- Keep [the server manifest](../Server/site.go), [asset staging](../deploy/stage-ride.sh) and the [offline checker](launcher/main.go) in sync. Only the ride document can compile WebAssembly. Avoid directory serving and keep the rest of the site's policy unchanged.
- Keep the browser session bound to the server origin and current account. Test revocation and native interoperability together. Private history and sensor data stay outside room messages except for the explicitly shared power and cadence.
- Test physical power, cadence, heart rate and shifting on each platform. Every resistance change needs independent checks for acquisition, minimum load, stale input, write failure, disconnect, pause and release.
