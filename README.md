# openballern

**Alpha Stage 2 · 0.2.6 · Apple silicon Mac, Windows, Linux and WebGL 2**

[Ride in your browser](https://ballern.finn.wtf/ride/) · [Windows and Linux builds](Platforms/README.md) · [iPad · Build it yourself (untested)](Platforms/iPad/README.md#install-on-your-own-ipad)

Connect a bike or power meter to ride in your browser, or watch a recorded lap without hardware. The [portable clients](Platforms/README.md#ride-from-this-checkout) share 24 road routes, a 400 m outdoor velodrome, the full Nordschleife, 160 championship layouts, GPX, continuous Atlas free roam, opt-in weather, offline street packs, a 3D Garage with 14 bikes, local rider profiles, workouts and optional FTMS control across Windows, Linux and WebGL. Use **Ride together** to sign in, meet friends or join a scheduled ride. Companion imports saved routes, colors and workouts and accepts measured activities. A matching server supports opt-in measured competition on built-in courses. Nearby media and Atlas require a configured server. Physical trainer control still needs device testing.

[Download the Mac app](https://github.com/dr1pvfx/openballern/releases/download/v0.2.6-alpha.7/openballern-macOS-arm64.zip) · [Website](https://ballern.finn.wtf) · [Ride Atlas](https://ballern.finn.wtf/atlas) · [Build from source](#build-and-verification)

> Early hardware tests exposed excessive trainer resistance. The revised controls still need verification on a physical trainer. See [First ride](#first-ride) before pairing.

A native macOS indoor cycling game built with Swift, MetalKit, SwiftUI and CoreBluetooth. Ride 300 km of roads across eight worlds or lap the 400 m outdoor velodrome, with four cameras and a cadence-driven rider. You can ride offline, join as a guest or sign in. Signed-in rides appear on the public live map and friends can join. Scheduled events are invite-only.

![Free ride on Azure Coast](Preview/Azure-Coast.png)

## First ride

1. Unzip the download, move **openballern.app** to Applications and open it. Sign in, sign up or choose **Continue offline**. You can start from the ride card or open the optional pairing guide. On a built-in free ride, **Settings → First ride** walks through pairing, picking a loop and starting. Select the gear in the header to find settings and help.
2. Open your profile in the header and choose **Riders** to set height, weight and FTP. The defaults are 178 cm, 75 kg and 220 W. Set your own before choosing an FTP-based workout.
3. Close any other app controlling the trainer. Choose **Pair trainer** on the ride card or **Settings → Devices**, then **Scan Bluetooth**. Allow Bluetooth, wake the equipment and connect each device. Pair the KICKR CORE for power, cadence and resistance, the heart monitor for pulse and Click for shifting. The Cog is mechanical.
4. Return to **Ride setup**. Choose **Free ride** or **ERG workout** (including **FTP tests**), then **Worlds** or **Real world**. Check the course on the ride card and choose **Start ride**. If the current choices already suit you, go straight to Start. **Advanced options** holds gear range, traffic, weather and desktop controls. Starting a Bluetooth ride requests control automatically. The app requires an FTMS control point and live power. It pauses if power drops out.
5. Free shifting starts in gear 1. You can shift right away. If cadence drops out, you keep your gear and the ride clock keeps running. The trainer acknowledges minimum load before resistance ramps up. ERG temporarily reduces load below 35 rpm or when cadence goes stale. It ramps back toward your selected target when live cadence reaches 35 rpm again. If resistance feels excessive, **stop pedaling**. Use **Esc** or **End & release**. The summary reports whether the trainer acknowledged reset. A Bluetooth acknowledgment cannot verify mechanical resistance.

**Current validation limit**. Physical checks established power, cadence, heart rate, Click presses, ERG responses and simulation responses. Early testing exposed excessive resistance. The subsequent gear 1, restart, low-cadence and release changes have been tested with simulated inputs only. The new resistance feel still needs verification on the bike. See [Wahoo’s CORE firmware notes](https://support.wahoofitness.com/hc/en-us/articles/360000217839-KICKR-CORE-Firmware-Release-Notes) for device-specific issues.

### Remembered riders on Mac and iPad

Leave **Remember me on this device** on when signing in. The app saves the server session in Keychain for this local rider. It never saves the account password. With a single rider, the app checks the session on launch and goes straight to setup. When you start a ride, your virtual position appears on the public map and confirmed friends can join. Companion uploads remain off until enabled.

On a shared device, choose **Profile → Switch rider → Add rider**. Each person signs in once on their own local profile, even when sharing one online account. At launch, **Who’s riding?** lists the most recent rider first. Select a name to check just that rider’s login. Local settings, rides and progress stay separate. People using the same online account share the account’s online history.

Anyone who can open the app can select a remembered rider. Turn off **Remember me** before signing in on an untrusted device. **Multiplayer → Sign out** forgets the current login. If the server is unreachable, choose **Continue offline** and retry with **Use saved login** later. Expired sessions require a fresh sign-in.

## Rider companion

You can set up your rider in the browser before installing the game. Use a matching build of the website, server and Mac app. Install this release manually to enable [in-app updates](Updates.md).

1. Open **Sign up** on the game server, choose a public username and enter your email and a password of at least 12 characters. Confirm the password with the emailed link or six-digit code. Use your email to sign in on either device. For an older account, open **Sign in → Have a username-only account?** to link your email and keep your results.
2. In **Profile**, enter your display name, weight, height, FTP and weekly goal. **Estimate** offers editable ranges, watts per kilo or 95% of a 20-minute test. The preview shows the same power zones as the game. You can also choose a starting world, traffic and horn settings.
3. In **Garage**, choose a club bike, set the paint and select parts. Switch to **Jersey → Print** to draw or import a team logo. The browser previews the painted frame. The Mac renders all equipped parts and checks any Originals level requirements.
4. Save intervals in **Workouts**. **Training plans** pairs each session with a date, time and route. The calendar also handles solo rides and friend invitations. For a GPX group ride, each rider needs the matching track. You can export your route from **Routes**.
5. On the Mac, sign in at launch or under **Ride setup → Multiplayer**. Find your account workouts under **ERG workout → My Workouts**. To apply the web profile and kit separately, open **Ride setup → Online → Companion → Use website setup**. **Plans → Set up** loads a session, and **Routes → Use route** adds the track to Real Life for all local profiles.
6. In **Companion → Rides**, send past ride summaries with or without the original FIT and CSV files. The optional switch for uploading new online trainer rides resets when you switch profiles, sign out or quit. In the browser, **Ride history** exports summaries as CSV and downloads the original files when available.

**Privacy.** Your display name and username are visible to other riders. The server stores private companion records in your account, including any GPX geometry and ride files you send. Files can contain heart rate and location data. These transfers are separate from sharing a design or live position with other riders. Offline play works without registration. Read the [companion setup and storage guide](Server/companion.md) for local testing and retention details.

## Ride graph and bike computer

Choose **Graph** or press **Shift+G** for a wide history graph along the bottom of the ride. Switch between 5, 15 or 30 minutes and the full ride. Power bars use your training zones and the dashed guide marks FTP. Select the heart or cadence reading to toggle its line. Hover or drag across the plot to see the readings at that second. Move away or lift your finger to return to the averages for the visible window. The graph stays visible when controls fade. Choose **Compact** to move it below live power with the same range and sensor lines. Select the expand arrows there to bring it back, or **×** to close it. **Stats** controls the extra readings at the top and shows a three-minute chart when neither history view is open.

Choose **Settings → Bike computer** before riding, or click the pencil in the lower-right card header. The arrows cycle between your rider and four data pages.

- Choose **Transparency** or right-click an upper reading and select **HUD transparency**. Drag the slider to preview ride panel backgrounds from 0% (solid) to 100% (clear). **Default** restores 36%. Choose **Save changes** to keep it on this device or **Cancel** to discard the preview. Readings stay visible. The system’s **Reduce Transparency** setting keeps panels opaque.
- In **Top left**, **Top center** or **Stats**, choose a layout, then select any field in the preview or list to change its reading. **Classic** keeps the power zone bar. **Strip** puts four readings side by side. **Stats** configures the optional second row under the center panel. Save changes to keep your selections on this device.
- During a ride, right-click a reading on Mac or hold it on iPad to change that field, edit the panel layout, restore the original panel or map controls. Selecting speed still opens the power breakdown. The **Bike** category includes driving power, driving W/kg, zone and three-second drag area. **Power** uses measured watts before any game bonus.

To edit the lower-right panel, select **Pages**.

1. Select a numbered page, name it and pick a layout. **Focus** places one large field on the left and two smaller ones on the right. **Rows** includes power bars. The preview follows your edits.
2. Select each position and choose a reading from Power, Heart rate, Cadence, Road, Ride or Bike. **Reset page** restores the original layout, name and fields for just that page.
3. Edit any other pages, then choose **Save pages** to keep them on this device and display the selected page. Saving applies edits from all tabs. If you also changed upper fields, transparency or bindings, the button reads **Save changes**. **Cancel** discards unsaved edits.

A dash means the reading is unavailable or the interval is still filling. The three-column five-minute page shows progress and uses available samples until five minutes have elapsed. Heart rate change compares readings a minute apart. A negative number means your heart rate fell.

On Mac, leave this editor open for [local MCP access](#optional-ai-trainer). Coaching can stay off. Reconnect your MCP client after updating the Mac app and its registered executable. `bike_computer_read` lists the draft and saved pages, metric IDs and the field order for each layout. It shares page names and configuration only. To save one or more pages together, call `bike_computer_save` with the latest `session_id`, `revision` and a `pages` array. For example, this array puts five-minute power on the left, five-minute cadence above heart rate change on the right.

```json
[{"page":2,"name":"Intervals","layout":"focus","fields":["power5min","cadence5min","heartChange"]}]
```

Include the full list of fields for each changed page. Page numbers run from 1 to 4. Omitting `name` keeps the draft name. An MCP save takes effect immediately, even if you later cancel local edits. Other pages keep their unsaved drafts. Read again if the editor changed.

Use `hud_read` and `hud_save` for the top panels, transparency and [ride controls](#ride-controls). The reader lists the draft, saved values, valid layouts, positions, metric IDs, inputs, defaults and actions. Send the latest `session_id` and `revision` together with any combination of `panels`, `bindings` and `transparency` (a whole percentage from 0 to 100). The example below sets 65% transparency, changes two panels and assigns three controls. Add the two current guard values before calling `hud_save`.

```json
{
  "transparency": 65,
  "panels": {
    "topLeft": {"layout": "focus", "fields": ["power5min", "heart", "cadence"]},
    "topCenter": {"layout": "strip", "fields": ["speed", "distance", "averagePower", "elapsed"]}
  },
  "bindings": {"clickRight": "nextPage", "padLB": "compactGraph", "shift.h": "editLeft"}
}
```

Only the supplied settings change. Use `default` for an input to remove its override. These tools change local preferences without triggering ride actions. The page and HUD tools share a revision, so read again after edits.

The default flame under **Stats** shows **estimated calories (kcal)** for the ride. The estimate uses your power over time and assumes 22% cycling efficiency. It stops increasing at zero watts. **Work (kJ)** shows the mechanical energy you delivered to the bike.

## Road speed

Click **Speed** in the riding HUD to see a [live power breakdown](Preview/Speed-Breakdown.png). It shows wheel power, air drag, tyre and bearing losses, slope and the watts left for acceleration. A strong tailwind or descent can contribute power. **Stay together** displays group speed with your separate solo speed in the breakdown.

Open **Settings → Speed model** in Ride setup. Each rider can choose a preset for the next ride.

* **Virtual Racing** is the default, including for profiles with no saved preset. It uses a road tyre coefficient of 0.004 on pavement and reduces the effect of rider size on drag. The reference is [Zwift Insider’s solo road tests](https://zwiftinsider.com/wkg-tests/). Route averages can differ from the steady speeds in the preview.
* **Realistic** uses the fitted tyres on every surface and the full rider size estimate for drag. Choose this to compare how a change of tread affects a paved ride.

Both presets keep the same power readings, climbing physics, wheel inertia and braking. On hardpack and loose ground, both use the fitted tyres. Challenge bikes keep their drag and rolling penalties. Manual calibration takes priority in either preset, subject to those minimums.

Choose **Position & road** to set your posture, surface and Bluetooth power source. The preview shows total system weight, drag area (CdA) and rolling resistance (Crr). Move the power slider to compare steady speeds at four gradients and see how wheel power splits between air drag and rolling losses on the flat. The slider only affects the preview. Choose **Save settings** to apply your changes to the next ride.

**Calibration** accepts optional measurements. In **Garage → Bike** and **Garage → Rider**, the same numbers update as you change parts or measurements. The info button explains each value. Gold labels identify manual overrides or a bike’s minimum drag or rolling resistance.

**Compare with your equipped setup.** Change parts in the Garage or try a position in Speed. Signed values under each total show changes from the saved setup. Choose a speed and gradient beside **vs equipped** to see how many watts the new setup saves or costs. The default is 35 km/h on the flat. Both setups use the selected surface and power meter in dry, calm conditions at sea level. The info button shows power for each setup. Saving makes the new setup the reference.

![Road speed settings and steady speeds](Preview/Speed-Model.png)

* **Trainer / hub** is the default for KICKR CORE. It uses reported watts at the driven wheel. Choose **Pedals / crank** if your power feed is upstream of the chain. That option and simulated demo power allow 2.5% drivetrain loss on geared builds and 2% on straight single-speed builds. This setting describes the existing power feed and does not pair a second device. [Wahoo explains the importance of meter location](https://support.wahoofitness.com/hc/en-us/articles/20511148811154-Power-accuracy-KICKR-MOVE-CORE-tsg).
* **Loaded bike** includes bottles, luggage and fitted wheels. A measured weight overrides the catalogue estimate. Wheels also contribute rotational inertia during acceleration and coasting.
* **CdA** is the combined rider and bike drag area. Auto uses the fitted bars to pick a posture. A measured CdA replaces the rider and bike estimate. An open windbreak adds drag separately. The preview assumes solo riding in calm air. Drafting can lower the live **CdA 3s** value. Clear the CdA field in **Speed → Calibration** to return to automatic drag. Paint, logos and jersey colours have no effect.
* **Crr** is the dry rolling coefficient. On a custom build, measured width alone defaults to smooth tread. Choose a knobby tyre in the designer to change tread while keeping the measured width. Paved is the default. Choose hardpack or loose for an unpaved route. GPX files do not reliably describe the surface. A measured coefficient overrides both tyre and surface presets for rolling resistance. Rain and snow still add losses.
* Clearing a numeric field restores its automatic estimate. These local overrides apply to all bikes and routes on this rider profile until cleared. No calibration fields are added to shared designs or multiplayer updates.

**How rider shape affects drag.** The game estimates the area facing the wind from shoulder span, torso width and depth, hips, arms and legs. It compares your silhouette to the regular build at your height, weight and riding position. The ratio adjusts the rider’s share of the height and weight estimate. Virtual Racing uses the square root of the resulting scale factor, so both presets agree on the reference rider. The reference bike contributes 0.04 m². Frame profile, wheel choices and aero accessories can change that contribution. This is a game estimate. [Cycling research on frontal area](https://pubmed.ncbi.nlm.nih.gov/22856240/) explains why posture matters.

Speed follows the [road cycling power balance](https://collections.lib.utah.edu/dl_files/b4/8e/b48ef26086091662c561e673d7bd990d77868437.pdf) with signed relative wind and a midpoint integration of kinetic energy. Grade is rise over horizontal distance. Gravity uses the sine of the road angle, and tyre force uses its cosine. GPX gravity uses height change along the 3D track, which avoids false steep pitches at switchbacks. Calm rides use standard air density adjusted for altitude. Live GPX weather uses local pressure and temperature directly. On GPX routes the game estimates [corner braking](https://www.jsc-journal.com/index.php/JSC/article/view/1185) from curvature ahead and surface grip. Brake work reduces virtual speed without changing power, trainer commands or workout goals.

**Reference check.** At 200 W at the hub, 84 kg total, CdA 0.32 m² and Crr 0.004 in calm air at sea level, the model settles at 34.14 km/h on level ground, 15.01 km/h up 5% and 57.57 km/h down 5%. In Realistic, the stock 75 kg rider on the loaded Terra Race with gravel tyres reaches 33.36 km/h on the same flat road. The tests also compare force terms against the published example on pp. 290–291. The presets and grip budgets are estimates. Rider position, pressure, road condition, cornering technique and shelter can change outdoor results.

## Real Life · Free roam

1. Open **Ride setup → Real world → Free roam**. Choose Hamburg, Berlin or Amsterdam, enter latitude and longitude, or paste a coordinate pair such as `53.557960, 9.997469` into either field. The starting point is only used for this session.
2. Adjust heading, steering and weather under **Advanced options** if needed. Enable **Allow online maps** so the app can load nearby streets as you steer. Choose **Use free roam**.
3. Pair your trainer and start with your usual gears or ERG target. Press **V** to see nearby streets, your recent trail or friends on the world map. **F** ends the ride. Free roam has no finish line.

| Input | Steer | Brake |
| --- | --- | --- |
| Gamepad connected to macOS | Left stick or D-pad | Either trigger |
| Keyboard | Hold ← / → or A / D | Hold X |
| Zwift Click v2 | Dedicated left and right arrows | Use X |
| Two-button Click | Enable **Zwift Click steering** for short − / + turns | Use X |

Keep the ride window in focus and centre the stick after a pause. The Click shifts by default. When its two buttons steer, use ↑ / ↓ for gears or ERG and Shift+D for Devices. Braking slows the virtual bike and leaves the ERG target unchanged.

The rider gently follows the street direction when you release steering near the centreline. You can turn at junctions, leave the road or turn around by holding the brake and steering at a stop. Mapped buildings and open water block travel. Bridges, paths and terrain depend on local coverage. If streets stop loading, the ride pauses at the edge of coverage. Resume once new tiles arrive.

![Steering across Hamburg in free roam](Preview/Free-Roam.png)

## Real Life · GPX routes

[Watch a Hamburg ride](Preview/Hamburg.mp4) · [Import screen](Preview/Real-Routes.png) · [Nearby roads](Preview/Real-Map.png) · [Friends map](Preview/World-Friends.png)

1. Open **Ride setup → Real world → Routes**. Browse **Atlas classics**, the **RSVE** club routes or **Saved**, or choose **Use own GPX**. Hamburg and the five RSVE tracks are bundled for offline riding.
2. Check the [map and weather options](MapStudio.md). Missing areas stream by default when you choose **3D** or **Use route**. Select **Preload route → Download map** to save the entire course. When complete, streaming turns off for that route. Choose **Weather** below **Location** on the ride screen or in **Advanced options**. **Off** gives calm, dry roads. **Live** checks current conditions. **Manual** lets you set wind direction, speed, rain and time of day.
3. Switch **Reverse** on beside the map preview to start at the other end or ride a loop in the opposite direction. Switch it off for the original direction. In **Companion**, set **Reverse** beside the route before choosing **Use route**.
4. Point-to-point routes default to **Turn around**. The map labels **Start / Finish** and marks **Turn around** in gold. The preview includes both legs and the U-turn. Your rider slows at the checkered gate, turns and finishes back at the start in one activity. Open **Out & back** and switch off **Turn around** for a one-way ride with separate **Start** and **Finish** markers. Loops finish after one circuit.
5. Click **Use route**, then start riding with your paired trainer. The rider follows the GPX line automatically. Free shifting responds to the route and weather. ERG preserves the specified power target. A workout can end the ride early. The built-in worlds retain their repeating laps and green jersey sprints.
6. Click the minimap or press **V** while riding. Switch between nearby streets, the full route and the world. The arrow shows travel direction on a north-up map. The weather panel shows source wind speed, compass origin, a downwind arrow and the current headwind or tailwind component.

Bundled courses include [mapped trees, hedges and street furniture](Resources/Vegetation/README.md). Atlas supplies additional areas automatically. If scenery is missing, the GPX road still follows the course and its elevation profile.

![Real Life in Hamburg with public data](Preview/Real-Ride.png)

### Riding with friends

Sign in and start a ride to appear in **Friends → Riding now**. Choose the same GPX file and direction to see each other on the road, cheer, draft or use **Stay together**. Different routes and free roam share the live map. See [Friends and group rides](#friends-and-group-rides) for scheduled events.

Your virtual position is public during a signed-in ride, including while paused. A room code groups riders on the road and anyone with the code can join. The map uses your virtual position on the GPX or your steered position in free roam. The game never requests the Mac’s physical location, but your route may reveal real places. Finish or sign out to stop sharing.

### What stays local

* Imports remain on this Mac in `~/Library/Application Support/OpenZwift/Tracks`. All local profiles can use them. Removing a route deletes the reusable track. Previous ride summaries and FIT files, including any maps of ridden sections, remain on the Mac. Importing a GPX does not send the file to the game server. You can separately save it to your private companion library.
* **Stream missing areas** and **Preload route** request area numbers from the game server and, for gaps, OpenFreeMap and Mapzen terrain on AWS. These requests can reveal the general area. A completed preload works without map requests. **Manage download → Remove download** clears shared downloaded tiles for that area.
* **Real Life exports** include location by default. Review the [Strava and Garmin options](#strava-and-garmin) before sharing a route that starts or finishes near home. These exports are separate from live position sharing.
* **Live** weather sends virtual coordinates rounded to 0.01° to Open-Meteo. This is separate from map downloads. **Off** and **Manual** make no weather requests. File import interpolates gaps in GPX elevation or uses a flat fallback.
* A live ride sends its route fingerprint, progress and virtual position. For a local-only GPX ride, choose **Continue offline**, disable streaming and choose **Off** or **Manual** weather.
* **Advanced options → Help improve scenery** lets the server count the map areas visited on this ride. It saves totals per area without a rider or route ID. The switch starts off and has no effect on map visibility or friend access. See [the multiplayer protocol](Multiplayer.md).

### Simulation and limits

**Failed experiment · Apple Maps chase view.** We removed the Real graphics option. On the Hamburg route, the scale of the road in Apple Maps varied with the terrain. The separate Metal camera could not keep the bike at the right size and angle. GPX rides and free roam draw the rider and scenery together in Metal.

GPX files can contain tracks or routes in UTF-8 XML, up to 32 MiB and 250,000 fixes. The importer takes the longest continuous section between 20 m and 500 km, joining adjacent segments only within 15 m. Sparse waypoints are connected directly. GPS noise and implausible altitude spikes are smoothed, so distance, climb and grade can differ from the recording. The Hamburg sample measures about 8.32 km after smoothing.

Metal builds the scene around the rider as you move. Terrain blends into the GPX road. OpenStreetMap provides mapped roads, building footprints, land cover and waterways. Building heights can be defaults where surveys are incomplete. Windows, trees, lighting and lane markings are stylized. The route has a standard road width even on paths. GPS conflicts, tunnels, bridges, intersections and tightly folded tracks can differ from the street. Detail is bounded in dense areas. Missing tiles leave a partial scene or the plain rideable GPX road.

Live weather refreshes every 15 minutes or after moving 5 km, at most once per minute in normal operation. Forecast failures retry with a delay. Samples over an hour old are dropped. Wind is projected onto the current road direction. Crosswind changes apparent airspeed, temperature and surface pressure affect air density, and rain or snow increase rolling resistance. Cloud cover, day and night, rain and snow change the view. For speed, the 10 m wind estimate is scaled by 0.75 to approximate [wind at rider height on open ground](https://www.fao.org/4/X0490E/x0490e07.htm). Buildings and trees do not shelter the rider. The weather panel shows forecast wind. Click Speed for rider-height components. The trainer uses its separate 10 m weather mapping. Weather adds at most 2.5 percentage points in either direction to the simulated slope before existing trainer limits and ramps. Gear 1 retains minimum load. The wind response has been tested with simulated power only.

### Data and attribution

* Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) under [ODbL](https://opendatacommons.org/licenses/odbl/1-0/), via [OpenFreeMap](https://openfreemap.org/) and © [OpenMapTiles](https://openmaptiles.org/). The Hamburg sample uses a [FOSSGIS OSRM bicycle route](https://routing.openstreetmap.de/about.html) trimmed to a section around the Alster, with interpolated elevation. The route geometry is available under ODbL. [Improve the map](https://www.openstreetmap.org/).
* [Terrain Tiles on AWS](https://registry.opendata.aws/terrain-tiles/), accessed December 13, 2026. See [Mapzen and its underlying elevation sources](https://github.com/tilezen/joerd/blob/master/docs/attribution.md). The world overview uses reduced-precision [Natural Earth land polygons](https://www.naturalearthdata.com/downloads/110m-physical-vectors/110m-land/).
* [Open-Meteo weather](https://open-meteo.com/en/docs) and [elevation](https://open-meteo.com/en/docs/elevation-api), with [Copernicus DEM GLO-90](https://doi.org/10.5270/ESA-c5d3d65). Data is transformed into route heights, weather visuals and drag under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The app uses the [noncommercial public service](https://open-meteo.com/en/terms). Live data requires an internet connection and is subject to provider availability and quotas.

For a replayable rendering check, run `scripts/heavy -- dist/openballern-dev.app/Contents/MacOS/openballern --real-previews /tmp/openballern-hamburg`. This fetches scenery and weather for the bundled Hamburg example only and uses simulated input.

## Worlds and multiplayer

Choose **Ride setup → Worlds**. Select a route, then choose Free ride, a workout or an FTP test. Your choice is saved on your local profile. Lap ghosts and fastest lap times are specific to the route.

Open **Grand Prix → All** for the [full 20.832 km Nordschleife](GrandPrix.md#the-full-nordschleife) and [160 World Championship layouts across 78 venues](GrandPrix.md). Search for `Green Hell` to ride from T13, through both banked concrete turns and along Döttinger Höhe, back to T13. The 22.835 km historic version has its own lap records. Pick **2026** for the current calendar or **Historic** for earlier configurations. Search for a venue, country or season. Each layout has a separate lap time, ghost and multiplayer room. Expect a low-poly interpretation of the track and its surroundings, with reconstructed scenery on historical layouts.

For track cycling, choose **Track → Glenmore Velodrome**. The design takes its 400 m lap, concrete surface and 29° banking from the [Calgary Bicycle Track League's description](https://cbtl.ca/about-us/). The straights, transitions and surroundings are a stylized interpretation. Ride counterclockwise on the level black line with no motor traffic. The banking lifts the outside lanes while the trainer stays at 0% grade in simulation. Each lap includes a flying 200 from the far straight to the finish. Ten laps cover 4 km.

For base miles, open **Flat · 0%**. The first row has four straight roads that continue through the lap line without a turn. The second row has four winding roads at the same constant grade. All eight stay at 0% for the entire ride. Your power and speed settings still determine your pace.

Find the eight familiar laps under **Original routes**. Choose **Rollers & climbs** for anything from a short sprint circuit to a long mountain pass. Distances and ascent below are per lap.

![Original worlds with elevation profiles](Preview/Worlds.png)

| World | Original route | Flat route · 0 m ascent | Rollers & climbs |
| --- | --- | --- | --- |
| Midnight Circuit | 10 km · 45 m | Neon Straight · 5 km | Neon Sprint · 2 km · 6 m |
| Glacier Fjord | 12 km · 184 m | Polar Straight · 10 km | Glacier Rise · 11 km · 88 m |
| Azure Coast | 8 km · 116 m | Coast Straight · 20 km | Beacon Road · 13 km · 82 m |
| Suncrest Dunes | 4 km · 21 m | Desert Straight · 40 km | Oasis Rollers · 7 km · 45 m |
| Blossom Valley | 6 km · 52 m | Petal Path · 3 km | Orchard Hills · 9 km · 109 m |
| Alpine Divide | 24 km · 402 m | Snowline · 8 km | Summit Pass · 17 km · 501 m |
| Ember Ridge | 20 km · 435 m | Lava Flow · 15 km | Cinder Kick · 5 km · 91 m |
| Copper Canyon | 16 km · 293 m | Copper Flats · 25 km | Mesa Steps · 10 km · 170 m |

### Riding with someone

1. Use the same game server. Multiplayer defaults to `https://ballern.finn.wtf`. For a self-hosted server, open **Advanced options** before signing in, enter its HTTPS address and choose **Done**.
2. Sign in at launch or choose **Sign up** with your email, password and a public username, then verify your email. Open **Multiplayer** to choose an optional room code. To ride as a guest, choose **Continue offline → Multiplayer → Guest** for a random nickname. See [Rider companion](#rider-companion) for account setup and transfers.
3. Pick the same route and leave the room code blank to meet on the public road. Use a matching code of up to 16 letters or digits to group riders. Signed-in riders remain on the public map and friends can join them. For a restricted event, schedule an invite-only ride. Enable **Stay together** for group pacing.
4. Return to **Ride setup** and start a ride. Pair your trainer in **Devices** before starting. Riders running a development build can use a separate demo classification for sprints and group pace.
5. The nearby list shows position gaps, power and jersey colors. Click the clapping hands to cheer. Choose **Leave** or **Sign out** to disconnect. Switching riders disconnects the current session and preserves remembered logins. Choose **Continue offline** at launch or sign out to ride offline.

![Multiplayer lobby](Preview/Multiplayer.png)

**Stay together** blends the group's moving speeds and helps close gaps. Riders must keep pedaling. When riding ungrouped, follow a moving rider in your class to draft, even with Traffic off. The effect is strongest directly behind them, weakens in crosswinds and fades out by 18 m. **CdA 3s** in the ride stats shows your effective drag area in square metres over the last three seconds. Click your speed for the power breakdown. These features adjust virtual speed only. FTP tests use solo physics. Group pace and drafting stop 50 m before the sprint and remain off to its end. Assisted rides are excluded from personal lap ghosts and lap records.

**Sprint** between the green gates at 250 m and 450 m on road courses, or from 200 m to the 400 m finish line on the velodrome. The fastest active rider in each room and class wears green. A pause forfeits the current attempt. An offline personal best also earns green during the ride. Sprint timing runs during workouts without changing ERG targets.

![Synthetic riders at the sprint gate](Server/web/pack.png)

**Privacy and records.** The server receives a nickname, session identity, world, room, bike model and primary jersey color, ride mode flags, position, climbing, speed, cadence and power. Sharing the full design is optional in Garage. Multiplayer telemetry excludes heart rate, FTP and your workout library. You can separately save personal data and files to [Rider companion](#rider-companion). Guests and demos earn no persistent online credit. Guests can view the leaderboard, including display names and totals. Other registered users can look you up by username. Registered trainer rides add to global distance, ascent, time, ride count, wins and per-world sprint records. Results rely on client telemetry. Guest sessions and sign-ins with **Remember me** off last only for this run. An interrupted connection retries while the local ride continues.

### Friends and group rides

Open **Ride menu → Friends**, or press **J** during a ride. Sign in with your email and password on the same server as your friends. Guest and offline rides work independently. Your friends and calendar follow your online account. Switch between saved logins using **Profile → Switch rider**.

1. Enter a friend's **username** with or without the @ and choose **Add**. They can accept or decline in Friends. Use the menu beside a confirmed friend to plan a ride together or remove them.
2. Start a signed-in ride. Confirmed friends see your course, progress, input and group pacing in **Riding now**. The list refreshes every five seconds while open. Friends can join while you ride or pause, even in a coded room. Finishing, signing out or losing the connection removes your marker.
3. For an invite-only ride, choose **Schedule**, enter a title, set your local date and time, pick a virtual world or a Real Life route, select friends and choose **Schedule & invite**. **Stay together** starts on. Invitations and replies appear inside the game. The Friends button shows a gold dot for requests and invitations or mint when a ride is available.
4. Open an invitation and choose **Going** or **Decline**. Hosts can cancel. The room opens 15 minutes early and closes 12 hours after the planned start. Joining marks you going. The first active participant can start without the host. Late arrivals start with the active host or the earliest active participant. Cancelling a ride, declining or losing access to an invitation disconnects affected riders from that room. Their current ride continues offline.
5. Choose **Join** beside an active friend. In a development build, a compatible demo can start in one click. Review trainer input and ERG settings before starting a recorded ride. If already riding, finish the current session first. Distance and climbing start at zero even when you join halfway through a lap. Scheduled rides appear only to friends who also have access to the event.

**Free roam.** Choose **Join**, enable **Allow online maps**, then **Load & join free roam**. When the streets have loaded, start to ride near your friend and steer independently. No room code is required. The server sends a virtual starting point and direction on an authorized join. The friends list contains no coordinates.

**Real Life routes.** Use the same GPX for automatic steering. All six bundled routes are available on every Mac. You can import the GPX or use a local reverse when offered. For a friend’s unscheduled ride on a supported server, you can also join in free roam at their current position without getting their GPX file. Each rider steers independently and can see the other on the map.

![Riding now and upcoming rides](Preview/Friends-Live.png)

[Plan a ride](Preview/Ride-Planner.png) · [Join a friend](Preview/Join-Friend.png) · [Scheduled GPX ride](Preview/Group-Ride.png)

### Blocking riders

Click a cyclist in the game, their name, their video tile or their row in the nearby list. Confirm **Block**. The room icon also lists nearby riders and anyone sharing a map position.

Blocked riders disappear from your rides and map immediately. You stop hearing and seeing them in voice chat, and they lose access to your microphone and camera. This works even when voice chat is switched off. Press **L → Blocked → Unblock** to allow a rider back.

Blocks stay on this Mac for the selected local profile and server until you remove them. They follow an account through name changes, new rides and reconnects. A new guest sign-in creates a new identity. Other riders can still see your cyclist and any position you choose to share. For a private ride, use an invitation-only group.

### Proximity voice and video

Sign in or join as a guest. Press **L → Voice** and turn on **Proximity voice chat**. It starts off for each local rider. You can listen without granting microphone or camera access.

- **Hold K** to speak. On Zwift Click v2, hold **A** on the right pod. On Click v1, press and hold **+ and − together**. Release to mute. If macOS asks for access, grant it and press again.
- You hear nearby riders within **50 m** along the course in the same room. Volume fades after the first 10 m. Virtual courses wrap at the lap line. GPX rides use distance along the same route. Free roam and the desktop HUD stay silent.
- **Show video above riders** displays a small camera view in place of a visible rider's name while they talk. **Share my camera while talking** is a separate choice. Your camera targets 640 × 360 at 30 fps. Both video switches start off.
- Use the speaker button on the multiplayer HUD or turn off **Proximity voice chat** to silence everyone and disconnect media. Pausing, opening a menu or leaving the ride disconnects media. Losing focus releases the talk button. A single press cuts off after 60 seconds.

Nearby people in your room may record what they receive. The game works without chat. See [LiveKit setup](deploy/voice/README.md) and [local media tests](Multiplayer.md#local-voice-and-block-tests).

### Discord on Mac

While the app is running, open **Discord → User Settings → Registered Games**. Choose **Add it**, select the running app and set the display name to **openBallern**. This is a local Discord setting. Check your activity sharing preferences in Discord to choose who can see it.

### Hosting a server

The native game and Go server run independently. A server hosts the [landing page](Website/), downloads, [status page](https://ballern.finn.wtf/status/), multiplayer and the SQLite database. See [Linux deployment](deploy/README.md), [server operations](Server/README.md) and [the multiplayer protocol](Multiplayer.md). When self-hosting, use a fresh database and your own hostname. Accounts are specific to their server.

## Ride controls

In **Settings → Bike computer → Controls**, choose **Zwift Click**, **Gamepad** or **Keyboard**. Select the input, then its ride action. On a keyboard you can also turn on **Shift** to map a second action to a key. Pick **Default** to restore a single input, or **Disable input** to suppress its ride command. Select **Save changes**. The bindings stay local to the device.

Assign **More transparent** or **More opaque** to change and save transparency in steps of 10 percentage points during a ride. **HUD transparency** opens the slider.

Custom mappings take priority during a ride. A button can turn a page, select a graph range, adjust a gear or target, open an editor and more. Each input has one action, and multiple inputs can share it. The original two-button Click supports + and −. Extra buttons depend on the v2 pod. The Click v1 voice chord, calibration tests, analog steering and braking, menu navigation, system shortcuts and Escape keep their dedicated behavior. Replacing a button used for steering or push-to-talk removes its normal ride function until you restore it.

On the start screen, use the arrow keys or a gamepad’s D-pad or left stick to highlight a choice. Return, Space or A selects. In **Workouts**, left and right switch between workouts and FTP tests. In **Routes**, up and down highlight a route. Confirm once to preview it and again on **Use route**. Delete or B returns to setup from the selection screens. Pairing, file selection and settings use the usual pointer or touch controls.

| Default control | Action |
| --- | --- |
| E | Switch between gears and ERG during a free ride |
| Hold K, Click v2 A, or Click v1 + and − together | Push to talk when proximity voice chat is on |
| Click + / −, arrow keys, or + / − | Shift gears, adjust free-ride ERG by 5 W or change workout intensity by 5 percentage points |
| Space | Pause or resume |
| Esc | End and release an active Bluetooth ride, including while its menu is open. Before a ride, return to **Ride setup**. |
| F or checkered flag | Finish the ride and save real ride data |
| M / D | Ride menu / devices |
| R / L | Choose a world in the development demo / open Multiplayer |
| J | Friends, live joins and scheduled rides |
| I / V | Choose GPX or free roam in the development demo / toggle the live map on a Real Life ride |
| P / G | Career / Garage |
| Shift+G | Show or hide the ride history graph |
| B | Choose a bike |
| O | Switch the current ride to the desktop HUD |
| C / H | Cycle through Chase, Wide, First person and Drive side / hide or restore the HUD |
| T / A | Toggle Traffic on a fixed course / report the current car with Anzeigen |
| X | Push a parked e-scooter or kick off a parked car’s side mirror when prompted on a fixed course |
| N | Skip a workout interval |
| W / S | Raise or lower power in a development demo free ride |
| Control + Command + F | Toggle full screen |

The 24 software gears adjust the Bluetooth FTMS simulation load on a fixed cog. Gear 1 always requests downhill coasting with zero simulated drag. Higher gears use the selected Light, Standard or Strong range. Terrain changes and ERG increases ramp gradually. Click presses get a faster response. Course speed uses measured power, body weight, gradient, rolling resistance and aerodynamic drag. Trainer firmware, the physical drivetrain and flywheel inertia all affect pedal feel. This implementation uses its own gear curve.

## Ride alerts

Use **Settings → Sound** or the speaker on the HUD to turn ride alerts on or off and set their volume. Three quick notes mark the start of a sprint. Two rising or falling notes tell you when the workout target goes up or down, including when you skip a block or adjust the workout intensity. Changes in measured power are silent.

The Mac remembers your volume and mute settings. Desktop HUD alerts are opt-in. Traffic horns, spoken coaching and proximity chat have separate controls.

## Traffic

Turn on **Traffic** under **Advanced options** in [Ride setup](Preview/Ride-setup.png) or press **T** while riding. The switch is off by default. Each rider keeps their own setting and can mute the horn with the speaker button. In a development build, enable Traffic and click **Start demo** to try it without a trainer. The first demo car starts its pass around eight seconds into the ride.

Every 2–4 minutes of pedaling, a car honks, overtakes and cuts in. Passing and parked cars each cycle through hatchbacks, wagons, SUVs, sports coupes, taxis and panel vans in a shuffled order. Click **Anzeigen** or press **A** within 12 seconds of the cut-in. Each car can earn **5 XP** once. The finish screen includes this bonus in Ride XP on saved Bluetooth rides. Demo XP is for practice only.

After cutting in, the car aims for 30% above your speed at the merge. Close the gap and it speeds up to stay ahead for up to 500 m. Drop back and the draft fades out. The strongest car or rider draft applies, with the same sprint and test exclusions. Drafting changes virtual speed and leaves your measured power, trainer settings and ERG targets alone.

Look for city scooters, twin-stem trail scooters, cargo models with a rear crate and seated scooters with larger wheels. As you approach a parked e-scooter or car, click **Push scooter** or **Kick mirror off**, or press **X**. The action plays as you pass. These roadside interactions are just for fun and earn no XP.

Traffic is local, even on group rides. Reports go to the fictional OZ Polizei in the game. Only the count is saved. Pausing, opening the ride menu or switching to Desktop HUD suspends traffic and silences the horn.

[Watch a pass with horn audio](Preview/Traffic.mp4) · [See the ride rewards](Preview/Traffic-Rewards.png)

![Anzeigen prompt during a pass on Azure Coast](Preview/Traffic.png)

## Watching a movie or using other apps

Press **O** on a ride, click the overlapping rectangles on the controls bar, or enable **Advanced options → Start over my desktop** in Ride setup before pressing Start. Switching mid-ride preserves the active ride, workout, recording and trainer connection. The 3D window goes away and rendering stops. The stats occupy a transparent, click-through panel over the selected display. It uses no screen recording or keyboard monitoring. The center stays open and the default top placement leaves room for subtitles.

The **bicycle in the macOS menu bar** opens the [HUD controls](Preview/Desktop-Controls.png). Move the pointer to the top edge if the menu bar is hidden. You can change layouts and individual elements while riding, pause or resume, finish a ride, or return to the game. Selecting openballern in the Dock also brings back the main window. An automatic finish leaves a short result on the overlay until you return.

| Preset | Starting layout |
| --- | --- |
| [Minimal](Preview/Desktop-Minimal.png) | One row with power, heart rate, cadence and the current gear or ERG target |
| [Medium](Preview/Desktop-Medium.png) | Adds elapsed time, distance, speed, grade, interval timer, power and heart rate history, and enabled coaching cues |
| [Full](Preview/Desktop-Full.png) | Splits metrics across both edges, adding power zone, W/kg, average and peak power, climbing, work, estimated calories, lap time, remaining workout time, cadence history, workout graph and tracked mission |

Choose **Numbers** and **Graphs & extras** to edit each preset independently. The route profile is off by default. Numeric readings and traces are separate toggles. Traces show up to three minutes of samples with averages over available readings. Under **Layout**, choose the main corner, scale, background opacity and display. These preferences stay on this Mac. Full-screen visibility depends on the player and macOS Space. If the player hides the HUD, try a maximized window.

**While another app is active**, use **Control + Option + Command + O** to return or **Control + Option + Command + E** to finish a started ride and release trainer control. These shortcuts are reserved only during desktop mode and shown when available. If another app already owns a shortcut, use the bicycle menu. Ordinary keys including Esc, Space and the arrows go to the focused app. The physical Click still works on Bluetooth rides.

![Full desktop layout over a synthetic wide-screen scene](Preview/Desktop-Full.png)

## Local careers

Choose **Profile → Career** in the header or press **P** during a ride. Press **G** to go straight to Garage. Career and Garage are available from **Ride setup** before pairing. Opening a menu during a real ride pauses it, including the usual interruption rule for FTP tests.

![Local career with synthetic ride history](Preview/Career.png)

- **Riders** creates separate local profiles. Each keeps its own records, FTP, XP, badges, goals, equipment and best free-ride ghost. Finish your current ride before switching. The leaderboard only compares profiles on this Mac.
- **Badges** has 25 lifetime awards. Select one to see its requirements and progress. Pin an earned badge to your name on the HUD.
- **Missions** has three weekly and three monthly goals. Pick one to track on the HUD. Distance, climbing and time update while you ride. Riding days and completed workouts update on save. Weeks start on Monday in local time. A weekly streak stays active until an entire week passes without a recorded ride.
- **Stats** charts distance, riding time, ascent, average power, work and estimated calories across the last 7 days, 30 days or all time. Select a metric and move the pointer over the bars to inspect a date. All-time records include 5-second, 1-minute, 5-minute and 20-minute average power and the fastest unassisted lap of the selected world.
- **Garage** opens the 3D designer. Each level from 2 through 20 adds another classic color, pattern or equipment option under **Originals**. You can preview every item at any level.

### Rider fit and body composition

Press **G → Rider → Body** to see a [live fitting preview](Preview/Body.png) while you edit. Drag to rotate. **Pedal** and **Pause** let you check the hip, knee and shoe position through the stroke. Select a preview cadence from 45 to 120 rpm. This runs directly in Metal and never sends trainer commands. During a ride the animation uses the incoming cadence.

* **Height & weight** adjusts overall proportions, seat position, reach and clothing. Existing profiles keep their saved weight and start at 178 cm until you set a height. The visual skeleton scales within 85–115% of its reference size so the grips and pedals stay reachable. See [different rider fits](Preview/Fit-Comparison.png).
* **Estimate** uses your height, weight, age and the sex input used in the [Deurenberg et al. adult equation](https://www.cambridge.org/core/journals/british-journal-of-nutrition/article/body-mass-index-as-a-measure-of-body-fatness-age-and-sexspecific-prediction-formulas/9C03B18E1A0E4CDB0441644EE64D9AA2). The game offers the estimate for ages 18–83 and BMI 13.9–40.9. The study reported a standard error of 4.1 percentage points. Individual errors can be larger. Height and weight alone cannot separate fat and muscle.
* **Enter %** uses a value you supply and needs no age or sex. Changing this value affects the avatar’s waist, limbs, face and muscle definition. The **Build** control adjusts width independently.

**Save rider** applies your measurements and kit together. **Reset → Revert to equipped** discards the draft. The same measurements are available in **Ride menu → Profile → Riders**. Changes to body measurements or **Build** affect the automatic [drag estimate](#road-speed) on your next ride. Body composition is optional. It changes the silhouette used for drag, with no separate bonus or penalty for a percentage. Measurements stay in your local profile, outside shared designs, saved looks and MCP fields. Only the active local rider and lap ghost use this fit.

[Watch the rider and drivetrain in motion](Preview/Rider-Studio.mp4) · [Compare the original and updated models](Preview/Graphics-Comparison.png)

### Designing your kit

Open Garage from **Ride setup**, or press **G** during a ride. Press **B** during a ride to open the bike picker. Drag the model to rotate it. The buttons below the preview focus the camera on the torso, face, frame, drivetrain, individual wheels or cockpit. The preview and ride use the same Metal geometry. In [Bike → Drivetrain](Preview/Drive.png), select **Crank** or **Cassette** for a close-up and press **Spin** to watch the chain, jockey wheels and sprockets. The 13 groupsets have different crank, shift and control details. On a single-speed frame, the cassette view is hidden. **Bars** shows the levers, tape and optional computer. Its screen graphic is decorative.

| Tab | What you can edit |
| --- | --- |
| [Jersey](Preview/Jersey-Print.png) | Fabric colors, pattern, sleeves, collar, cuffs, seams, zipper, hem and pockets. **Print** adds a name, independent chest text, number, crest and backing. Use **Flip** to check both faces. |
| [Rider](Preview/Character.png) | Build, skin, facial features, hair, beard, glasses, eyes, helmet and badge, gloves, shorts, socks and shoes. Set glasses to **None** to see eye changes. |
| [Bike](Preview/Wheels.png) | Choose a club frame, then change paint, fork, post, graphics, independent front and rear wheels, tyres, hubs, spokes, groupset, individual drivetrain parts, brakes, pedals, bars, stem, saddle and accessories. |

Pick a swatch, open the system color well, or click **Auto** or the hex code to enter a precise color. The circular arrow resets that field. Use **Add logo** to select a mark, draw on the grid, import a transparent or high-contrast image up to 16 MB, or reuse artwork on this kit. Images become tintable 32 × 32 single-color masks. The original file stays outside the profile. Printed text is limited to 18 characters.

**Looks** offers three coordinated styles and a shelf for named designs on this profile. **Keep draft** stores a look for later. **Save kit** equips the current draft. Closing the studio discards unsaved edits. Use undo, redo or **Reset** to recover a prior state while editing. Equipment such as the frame, wheels, tyres, luggage and bar type feeds the next ride’s [speed model](#road-speed). Changing parts never directly changes trainer resistance, physical gearing or ERG targets. Model-specific constraints such as a single-speed drivetrain still apply.

**Share design online** is off by default. When enabled on this profile, the equipped kit including its printed text and logo masks goes to the game server and nearby riders during online rides. Local look names, photos and other saved designs stay on the Mac. The green sprint jersey temporarily recolors fabric while retaining your print.

**[Design with Codex](DesignerMCP.md)** by leaving the Garage open. The local MCP server supports catalog discovery, live drafts, rendered PNG previews, reset and equip. Coaching can stay off. To reproduce the visual checks with synthetic data, run `scripts/heavy -- dist/openballern-dev.app/Contents/MacOS/openballern --design-previews /tmp/openballern-studio`.

![3D Garage preview](Preview/Garage.png)

### RSVE bikes and live cadence

Press **B** during a ride, click **Garage** in the header, or open **Garage → Bike**. All [14 club bikes](Preview/RSVE.png) are available at level 1. Drag the bike to rotate it, choose **Show rider** to see the fit, then **Save kit** to equip it on the current profile. Switching bikes loads the selected bike’s stock components, paint and decals. **Restore stock** clears bike changes while preserving your rider and jersey. Older saved kits retain their paint and wheel choices on the Orbea Terra Race.

![Garage bike selector](Preview/Bikes.png)

These are stylized 3D builds based on the 14 entries in the RSVE club gallery. The Backroad AL entry had no photo, so George Michael uses the green frame, black fork and tan tires from a [ROSE reference](https://www.rosebikes.de/p/rose-backroad-al-grx-rx610-1x12-ts-ausstellungsbike-groesse-55-cm-b-ware-163536). The KuBikes balance bike gains short cranks and an adult fit, and the indoor Zwift Ride gains virtual wheels. The catalogue works offline.

Press **C** three times from Chase to see the [drive side](Preview/Side.png). The rider’s hands and cleats follow each bike’s grips and pedals. The animation uses fractional Bluetooth cadence with the time of each reading. RPM determines crank speed. The initial crank angle is arbitrary. When the sensor reports zero or a reading goes stale after 2.2 seconds, the pedals stop while the wheels keep rolling with road speed. [Watch the simulated cadence preview](Preview/Pedaling.mp4) for a change from 60 to 98 rpm, coasting and a restart at 84 rpm.

### Earning XP

Every saved Bluetooth ride earns 1 XP per complete 30 seconds, 500 m ridden and 20 m climbed. Each measure counts separately. Level 2 costs 100 XP and each subsequent level costs 25 XP more than the last. Lifetime badges pay once. Fixed missions pay once per week or month. The adjustable weekly time goal starts at 90 minutes and carries no XP, so you can change it without affecting your level. The HUD estimates base XP. At the finish, the game adds bonuses and shows [unlocks, badges and personal bests](Preview/Rewards.png).

Career progress is calculated from eligible saved activities. Duplicate activity IDs count once. Demo rides, empty recordings and legacy mirrored sessions earn nothing. Existing local trainer rides count automatically. Older rides use the saved title to infer workout type and completion. When the original CSV is available, the app recovers detailed records from it. Otherwise those rides still contribute to totals. New workouts require every interval to be completed without skipping for completion awards.

### Personal lap ghost

Save a full unassisted lap in a Bluetooth free ride on the selected world to unlock **Ride setup → Advanced options → Race my best lap**. The switch starts off. Enable it to replay your fastest recorded free-ride lap alongside you. The translucent cyclist appears when nearby. The HUD shows the time gap at your current position. Each new lap restarts the comparison. The app stores a compact track of distance, time and cadence locally. This replay never sends trainer commands or changes your power targets.

![Riding with a personal lap ghost using synthetic measurements](Preview/Ghost.png)

## Workouts and FTP

### Set your FTP

Open your profile in the header and choose **Edit FTP**. Enter 40–600 W to preview W/kg and seven power zones, then click **Save FTP**. You can also edit FTP in **Riders**. The active rider's FTP at the start of a ride sets that ride's zones and workout targets. Changing FTP later affects future rides.

### Test your FTP

Choose **Ride setup → ERG workout → FTP tests → Ramp test**. Both versions use fixed ERG steps, so you can test without knowing your FTP. Pick **Lite** for smaller steps. Use a looping world if a short GPX route might end before your test does.

| Protocol | Five-minute warm-up | First measured minute | Increase each minute |
| --- | ---: | ---: | ---: |
| Standard | 80 W | 100 W | 20 W |
| Lite | 40 W | 50 W | 10 W |

The estimate uses 75% of your best continuous 60 seconds of measured power after warm-up, including efforts spanning two steps. Press **F** or the checkered flag to finish. A fresh cadence reading below 35 rpm can also finish a ramp once a valid estimate is available. If you complete all 36 measured steps the test ends automatically.

The **20 min test** has 20 minutes of preparation, a self-paced 20-minute effort with shifting and a five-minute cooldown. Its estimate uses 95% of the average power over the entire measured effort.

Only recorded Bluetooth efforts can offer an update. Pausing, opening the menu or losing sensor data during the measured effort invalidates it. The summary compares your starting FTP with the estimate. **Apply FTP** saves the estimate to that rider. Choosing **New ride** without applying keeps the old value.

[Ramp setup](Preview/Ramp.png) · [Test summary](Preview/FTP-Result.png)

### Workout library and winter plan

Choose **ERG workout → Library** to search 580 built-in workouts across 15 categories and your custom workouts by name, training goal or time available. Preview the intervals and their published method. Choose fixed watts, FTP targets or heart-rate feedback. In **Winter plan**, complete all four 45-minute rides each week for 13 weeks in one season to earn **Winter Madness**. See [training sources, heart-rate setup and the January 1 – April 1 calendar](Workouts.md).

### Workout builder

Percentage-based workouts scale with your FTP. At 240 W FTP a 90% interval targets 216 W. At 260 W FTP the same interval targets 234 W. The chooser shows the wattage range for the current rider.

Open **ERG workout → Builder** to type a duration and percentage of FTP or an explicit fixed wattage. Drag the colored bars vertically to edit targets. Use **Insert set** for repeats, up to 100 intervals. **Convert from W to % FTP** converts eligible fixed blocks to the nearest whole percentage using your current FTP. The builder previews rounding and leaves out-of-range blocks fixed. Choose **Save to Companion** for access across signed-in devices or **Save on device** for a local workout. Use **Save a copy** to keep an existing local workout intact.

![Workout editor](Preview/Builder.png)

During a workout the white line shows measured power over the colored target blocks. Choose the last minute, last five minutes or full workout. The HUD shows current and next targets, the interval timer and total remaining time. ERG targets are clipped to 30–800 W.

![Workout with measured power and targets](Preview/Workout.png)

### Free-ride ERG

Choose **Free ride → Advanced options → Hold watts · ERG** and set a starting wattage, or switch during the ride with **E** or the HUD toggle. The initial suggestion is 60% of FTP rounded to 5 W, within 30–800 W. Click and the arrow keys adjust the target by 5 W. The desktop HUD has the same controls in the menu bar. ERG preserves the route and clock. Switching back on a Bluetooth trainer starts in gear 1. Your selected watts are remembered for that ride only.

![Free ride with an ERG target](Preview/Free-ERG.png)

## Recover a ride on Mac

If the app closes during a trainer ride, reopen it and go to **Profile → History → Interrupted rides**. Reconnect your trainer, choose **Continue ride**, then press **Space** when ready. The original start time and recorded samples carry forward. Time away from the bike stays off the ride clock.

The app saves the first measured second, then checkpoints every ten recorded seconds. It also saves when switching to the desktop HUD and when quitting. A sudden crash can lose samples since the last successful checkpoint. **Save FIT** exports the recorded portion and leaves it resumable. **Save to History** ends the recording locally.

If an older version already saved your last workout as finished early, look for **Resume workout** on its History entry. This fallback uses the current plan and FTP on a built-in course. It requires a matching workout, recorded targets and intact local files. Finishing replaces the short local activity and leaves previous uploads unchanged.

## Strava and Garmin

Recorded rides are saved under `~/Library/Application Support/OpenZwift` as a local library, CSV and FIT files. Activities include time, speed, distance, ascent, power, cadence and available heart rate. Demo sessions stay out of history. Automatic Strava sharing starts off. Garmin exports are manual.

### Connect once and auto-upload

1. On Mac, open **Profile → History → Connected apps** before your first ride. Sign in with an openballern account. Choose **Connect Strava** and sign in to the same account on the website. Select **Connect** beside Strava and approve upload access.
2. Return to the app and check the athlete number. Choose **Refresh** if needed. Enable **Auto-upload to Strava** here or under **Training apps** on the [Connections page](https://ballern.finn.wtf/connections). The website setting follows the linked account until you turn it off or disconnect.
3. Stay signed in while you ride. Live map visibility is separate from completed ride uploads. When a new Bluetooth ride finishes, the app saves locally first and sends a FIT through the server. Your existing auto-upload setting carries over. Automatic uploads include the simulated route, start and finish. A ride without a map stays local for manual export. A GPX or steered path can reveal a sensitive location. For a [map-free ride](FIT.md), turn off auto-upload before riding and export manually. It includes time, speed, distance, power, cadence and recorded heart rate. The server requests **Only Me**. Check the finished activity on Strava for its final visibility. The separate Companion backup switch is optional.
4. Check the ride summary for status. For a pending upload use **History → Share → Connected apps → Check status**. If the connection dropped, check Strava before manually retrying. The app never sends old rides automatically.

In WebGL and the Windows and Linux launchers, sign in and enable Strava auto-upload in [Connections](https://ballern.finn.wtf/connections) before starting a measured ride. Clear **Use my Strava auto-upload setting for this ride** to skip one upload. Replays, demo sessions, recovered rides and offline rides never upload automatically.

If the server lacks [hosted credentials](Server/README.md#connected-apps), choose **Personal Strava** in Connected apps. Use a personal API application as described below, then turn on the switch. This setting stays with the local rider’s Keychain entry. It takes priority over hosted uploads and sends the virtual ride directly to Strava, with its simulated map. Check the activity’s visibility after upload. Reconnecting requires a new opt-in.

### Export individual rides

**All rides export as virtual cycling**, including Real Life GPX and free roam. Direct and hosted uploads request [Virtual Ride on Strava](https://developers.strava.com/docs/uploads/). Both include “Recorded with openballern · https://ballern.finn.wtf” in the description and explain that speed and distance come from recorded power. The FIT lap and session both carry the virtual sport so manual imports can identify it too.

**Real Life** includes a simulated map by default in the native app. The mapped FIT follows the section you rode, including reverse routes and mid-ride joins, or the path you steered in free roam. It includes elevation, start and finish. The sensor readings and ride clock come from your session. Keep the mapped FIT for free roam because history and CSV have no coordinates to rebuild it.

**Ride data** includes active time to the millisecond, distance from zero to the finish, average and peak speed, work in joules and the app’s calorie estimate. Pauses stay outside the active clock. Built-in courses include simulated elevation and a [virtual map](FIT.md). Glenmore follows the oval in Calgary. Fictional roads use offshore coordinates. In the Strava sheet, turn off **Include the simulated course map** to omit the coordinates. Descent is included for built-in courses and mapped GPX rides.

- In the [Strava sheet](Preview/Real-Life-Strava.png), turn off **Include the ridden GPX route and elevation** or **Include your steered path and elevation** to omit the map and elevation profile. The default activity name also omits the route name. If you edited the title, review it before sharing. Direct mapped uploads request [Only Me visibility](https://developers.strava.com/docs/reference/#api-Uploads-createUpload). For a manual upload, choose **Only Me** in Strava. Check the processed activity for its final sport and visibility. [Strava’s virtual trainer guidance](https://support.strava.com/en-us/articles/15401857-virtual-trainer-activities-on-strava) explains how virtual rides count toward stats and challenges.
- On the Garmin button, the map icon indicates a mapped FIT. The adjacent menu offers **Virtual cycling without a map**. Garmin Connect applies its own privacy and activity settings.

Mapped archives use the suffix `-Real-Life.fit`. For older road-tagged files, export again from History to get a virtual cycling copy. The original archive and previously uploaded activities stay unchanged. History can rebuild a missing mapped GPX file from the original route and CSV. If the track is missing, reimport the same GPX in the same direction or use the map-free option.

From **History** or a ride summary, choose a destination.

- **Garmin** reveals the FIT file in Finder and opens [Garmin Connect Import Data](https://connect.garmin.com/app/import-data). Drop the selected file on the page and confirm the import. Garmin documents this [manual FIT workflow](https://support.garmin.com/en-GB/?faq=Ht3ZP52Kju075uKvqTqu99).
- **Strava** offers a manual file upload and direct OAuth upload. For a manual upload, right-click or long-press the Strava file button to **Copy Strava description**, open the file upload page with the button, select the FIT and paste the description. For direct upload, use a personal app from [Strava API settings](https://www.strava.com/settings/api) with `localhost` as the callback domain. Enter its ID and secret in the app, complete authorization, and choose **Upload to Strava** for the selected ride. Connection alone does not publish an activity. The app uses the [activity:write scope](https://developers.strava.com/docs/authentication/) and stores credentials in macOS Keychain per rider. Forgetting an account removes local credentials. Revoke app access separately in Strava if needed. [Upload processing](https://developers.strava.com/docs/uploads/) is asynchronous. Once an upload ID is known, check its status from History. If a submission loses its network response, check Strava before retrying.

## Optional AI Trainer

Open **Ride menu → Settings → AI Trainer**, choose a coaching source and turn on coaching for this ride. In a development build, select **Start demo** to try it without hardware. Automatic cues begin after 30 seconds, then every 2, 3 or 5 minutes of active riding. A cue can wait for an interval announcement to finish.

The **Spoken cues** switch starts on. Choose a voice, set the volume and click **Play sample**. Workout cues announce the target and duration as each step starts, with a ten-second warning for longer blocks. Pausing, dismissing a hint or disabling coaching interrupts playback. Turn off spoken cues for text alone. Speech synthesis runs on this Mac.

On Apple silicon with macOS 15 or newer, choose **Add Phonon · 96 MB** to download the optional [Phonon 31M English model](https://huggingface.co/gradium/phonon-31m-en) and [voices](https://huggingface.co/gradium/phonon-voices) from Gradium under Apache 2.0. The app verifies the archive and prepares it for this Mac. Allow about 220 MB of disk space after installation. Choose **Juniper** or **Miles** for US English, **Freya** or **Hugh** for UK English. The app remembers your choice. **Remove** deletes the voice pack and leaves your Qwen download alone.

Phonon works with either coaching source. A built-in Mac voice takes over if a spoken cue fails to generate or takes more than 1.5 seconds to prepare. The first generation after loading the pack can take longer than subsequent cues. On macOS 14 and Macs without the pack, choose an installed Apple voice.

### On this Mac · Alpha

On Apple silicon, select **On this Mac**, pick a text model and choose **Download**. Both downloads are optional and licensed under Apache 2.0.

- [Qwen3.5 0.8B](https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF) takes 533 MB and is selected on new installations.
- [Qwen2.5 1.5B Instruct](https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF) takes 1.12 GB. The app keeps using it if you already have it installed.

The app verifies each Q4_K_M download and stores it in `~/Library/Application Support/OpenZwift/Coach`. **Remove model** deletes only the selected file. The app remembers your model and coaching source. Coaching itself turns off at the end of each ride.

On-device coaching works offline. It skips Codex and the live ride MCP mailbox, even when the model is missing or fails. Qwen writes a short coaching sentence using your ride averages and peaks, recent power, cadence and heart rate, FTP, workout goal, current and upcoming targets, remaining work and last answer. After five minutes, it also sees four chronological summaries covering the ride so far, including the ERG targets actually recorded.

During a ride the coach remembers the last six tips you saw. It rotates techniques and checks for repeated wording. Only topic labels go back into the prompt. A pause keeps this memory. Ending the ride or turning the coach off clears the tips.

The coach compares recent effort with your ride average. During repeated efforts it can compare cadence over the same 30 seconds in each effort when the recorded targets match and both readings are complete. The ride card shows the measured comparison separately from the model's words.

For Bluetooth rides, the coach can use up to five recent rides from the active rider's local library over the last 90 days. It prefers completed sessions on the same preset or catalog workout and otherwise uses the same ride mode. Names, routes and past recordings stay out of the prompt. These comparisons never set your targets.

Local workout summaries and recovery files keep the latest 32 intensity changes, distinguishing your manual changes from approved coach proposals. After a manual adjustment the coach can check in once you've spent 30 seconds at the new setting in the same interval. A gear change or automatic interval transition doesn't count.

If you say **Too hard**, the coach acknowledges it immediately, even when you're on target. Once the question closes, it waits 12 seconds of active riding and requests a follow-up about taking a break if you're still in the same interval.

The app checks the complete sentence before showing it or speaking it. Qwen chooses its own wording. The filter looks for a coaching action and screens for numbers, medical claims, effort changes and trainer commands. If a draft fails, Qwen gets one shorter rewrite. If neither draft passes, the model is unavailable or generation takes too long, the HUD labels the fallback **Basic · on device**. The app supplies all check-in buttons, wattages and intensity confirmations. ERG controls the load automatically. There is no need to chase watts. This alpha can miss how you feel. Pause whenever you need a break.

The coach can check in early when you settle into a working interval or when cadence or power stays low. To answer on the main ride HUD, follow these steps.

1. Choose **Feels right** or **Feels off**. If the effort feels off, choose **Too hard** or **Too easy**.
2. Use the buttons on the card, **1 / 2** on the keyboard or **− / +** on Zwift Click for the left and right answers. Default Click shifting resumes after the question. Custom mappings, voice chords and steering keep priority. Desktop HUD cues are informational.
3. During an eligible ERG workout, review the proposed watts and new intensity for **the rest of the workout**. **Apply** changes intensity by five percentage points through the usual ride controls. **Keep**, dismissal, a 20-second timeout, pause or an interval change leaves the target alone. No automatic changes follow from the model or sensor readings alone.

Free rides, FTP tests and heart-rate-controlled intervals receive no intensity offers. An increase needs a report of **Too easy**, steady pedaling on target and a working interval. The coach caps increases at 105%. Use the regular workout controls for manual changes.

For a local inference check, set `OPENBALLERN_TEST_COACH_GGUF` to the verified GGUF file and run `scripts/heavy -- swift test --filter CoachModelTests`. Normal tests skip the weights and require no model download.

### Codex and MCP

![AI Trainer controls](Preview/Coach.png)

With **Codex** selected and automatic cues enabled, the app invokes the signed-in [Codex CLI](https://developers.openai.com/codex/noninteractive/) in ephemeral, read-only mode. This sends current ride metrics, FTP, interval targets, and up to five minutes of 30-second averages including heart rate to OpenAI and uses your Codex allowance. It omits rider names, custom workout text and account credentials. If Codex is unavailable, the HUD labels the fallback as a local cue. Disable automatic cues to use just the local MCP tools and workout announcements.

In a source checkout, run `./scripts/install-coach.sh` to register the local tools with Codex. The [MCP server](https://developers.openai.com/codex/mcp/) is named `openballern`. If it is missing from an existing chat, start a fresh chat after reloading Codex. Ask Codex to read your ride stats and show one short pacing cue in the game.

| Tool | Purpose |
| --- | --- |
| `ride_stats` | Read current metrics and remaining intervals for an enabled live ride. The response includes a session id. |
| `show_hint` | Send a single plain-text line of up to 160 characters using that `ride_id` and `message`. |
| `clear_hint` | Dismiss a cue using the current `ride_id`. |

The local cache in `~/Library/Caches/OpenZwift/Trainer` is cleared on pause, finish or disable. Read access expires after eight seconds without a fresh frame. No tool lists saved rides, modifies workouts or controls the trainer. The server uses standard input and output and listens on no network port. Run `codex mcp remove openballern` to remove its Codex registration. If you move the checkout, rerun `./scripts/install-coach.sh` after rebuilding.

## Build and verification

### Install on your iPad

We provide the iPad source only. We don’t build or test the iPad app, so the latest code may need changes to compile or run. To build and install your own copy with Xcode on a Mac, follow the [iPad self-build guide](Platforms/iPad/README.md#install-on-your-own-ipad).

### Build for Mac

Requires macOS 14 or newer and Xcode with Swift 6.2 or newer. SwiftPM downloads the [LiveKit Swift SDK](https://github.com/livekit/client-sdk-swift) and its WebRTC and FFI frameworks on the first build. On Apple silicon it also fetches the pinned [llama.cpp framework](https://github.com/ggml-org/llama.cpp/releases/tag/b13368). The build script compiles the separate macOS 15 [Phonon helper](https://github.com/gradium-ai/xn-ptts/releases/tag/v0.10.2) on Apple silicon. Model weights are separate in-app downloads. The build script embeds the frameworks and creates an ad-hoc signed app for local use. The public alpha ZIP contains a Developer ID–signed, Apple-notarized app. The original bundle identifier, Keychain service and application support directories are retained for upgrades from OpenZwift. Launch the bundle for Bluetooth, microphone and camera permission prompts.

```sh
scripts/heavy -- swift test -c release
./scripts/build.sh
open dist/openballern.app
```

Mac and iPad release builds require a connected FTMS trainer to start a ride. Use the development app for the moving demo, simulated rides and preview rendering.

```sh
./scripts/build.sh --dev
open dist/openballern-dev.app
```

Run `scripts/heavy -- dist/openballern-dev.app/Contents/MacOS/openballern --roam-previews /tmp/openballern-roam` to test steering with live map data at the public Hamburg start. This performs network requests and uses synthetic rider input.

Generate offline previews with `scripts/heavy -- dist/openballern-dev.app/Contents/MacOS/openballern --snapshots /tmp/openballern-previews`. Replace `--snapshots` with `--traffic-previews` to capture a reproducible pass, report and reward. The app uses synthetic data and a Metal-capable GPU. The test suite uses simulated device packets, a loopback OAuth callback and mock upload responses. Tests do not connect to real sensors or publish activities.

Render the 14 bikes and lineup with `./scripts/bikes.sh /tmp/openballern-bikes`. Add `--motion` after the directory to generate 240 frames and an eight-second movie. The movie requires FFmpeg.

Render the desktop examples with `scripts/heavy -- dist/openballern-dev.app/Contents/MacOS/openballern --desktop-previews /tmp/openballern-hud`. Generate the Metal world thumbnails and pack checks with `scripts/heavy -- dist/openballern-dev.app/Contents/MacOS/openballern --world-previews /tmp/worlds`. The desktop examples composite simulated stats over original course scenery. They never capture the user's desktop. Set `OPENZWIFT_WINDOW_TEST=1` when running `swift test` on a Mac with a display to also exercise the native click-through and menu-bar tests. These briefly show test windows, use synthetic readings, and send no clicks to other applications.

Protocol references include the [Bluetooth Fitness Machine Service](https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/), [Heart Rate Service](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/HRS_v1.0/out/en/index-en.html), [Zwift Click Handler](https://github.com/jat255/zwift_click_handling), [Zwiftboard](https://github.com/thomaschampagne/zwiftboard), [BikeControl](https://github.com/OpenBikeControl/bikecontrol) and the [Garmin FIT activity profile](https://developer.garmin.com/fit/file-types/activity/). openballern is independent of the device manufacturers and training platforms.
