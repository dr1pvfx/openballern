# Virtual rides and Strava maps

Open **Training apps → Strava** and turn on **Auto-upload to Strava**. Your existing setting carries over when you update. Automatic uploads include the course map. If there is no route to map, the ride stays local for manual export. Automatic uploads cover new Bluetooth rides, including solo rides. They leave past activities alone.

Personal Strava sends directly from the device and takes priority over a hosted connection. For hosted uploads, stay signed in through the end of the ride. Mapped uploads request **Virtual Ride** and **Only You**. Check visibility on Strava after processing. An imported GPX or steered path can reveal a sensitive start or finish even on a virtual ride.

For an individual map-free ride, turn off automatic uploads before riding and use the map switch in the Strava sheet or web FIT download. The native Garmin menu also offers **Virtual cycling without a map**.

## How speed settings affect exports

The ride fixes its speed preset and equipment at the start. FIT records the resulting speed, distance and course position alongside the original power, cadence and heart rate. Changing presets later leaves saved rides and Strava uploads intact. Exporting an old ride again uses the archived data.

A mapped trainer ride should appear as **Virtual Ride** on Strava. Check the activity type and visibility after importing a file. [Strava’s indoor tag hides the map](https://support.strava.com/en-us/articles/15401857-virtual-trainer-activities-on-strava). Keep an original export before replacing an upload. [Restoring a deleted activity](https://support.strava.com/en-us/articles/15401877-how-do-i-restore-a-deleted-activity) loses kudos, comments and edits made on Strava.

The FIT file identifies the recording app as `openballern` in `file_id.product_name`. [Strava uses manufacturer and product IDs for device labels](https://developers.strava.com/docs/uploads/). The development ID is shared, so the app name may be missing on Strava. Direct and connected Strava uploads include this description automatically, even if the device label is missing.

> Recorded with openballern · https://ballern.finn.wtf
>
> Virtual Ride. Speed and distance are simulated from recorded power.

Strava’s file picker takes the description separately from the FIT. For a manual upload, right-click or long-press **Save mapped FIT & open Strava** in the app, choose **Copy Strava description**, then paste it on Strava. The same action is available on the map-free button. In WebGL and the desktop launchers, choose **Copy description** on the finish screen.

## Where the map comes from

- Grand Prix circuits and the Nordschleife use the route geometry and venue coordinates bundled with each layout. Historical diagrams without a surveyed alignment show the simulated layout near the venue.
- Glenmore uses the 400 m oval in Calgary. Fictional roads follow the in-game geometry at fixed offshore locations in the South Pacific. Riding on after a lap continues along the road.
- GPX follows the selected direction and start offset. Free roam uses the recorded path. Keep the mapped FIT for free roam because CSV contains no coordinates.
- A stationary effort or a legacy ride without a known course has no map. History can rebuild missing built-in maps from the saved course and CSV.

## Client and server compatibility

The FIT session and lap identify cycling (2) and virtual activity (58). Mapped records carry signed latitude and longitude in FIT semicircles. Strava uploads set `sport_type=VirtualRide` and omit the stationary override for mapped rides.

Update both the app and hosted API for mapped auto-upload. A writable Strava entry in `GET /v1/connections` advertises `autoUpload`. Enable it with `POST /v1/connections/strava/auto-upload` and the linked account's ID.

```json
{"account":"123","enabled":true}
```

The response contains `autoUpload`. To disable it, set `enabled` to false. The server checks consent again when the client sends the automatic upload. Reconnecting resets consent. Rebuild the portable course catalog with the web client so circuits include their geographic origins.
