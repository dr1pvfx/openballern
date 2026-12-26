# Virtual rides and Strava maps

Open **Training apps → Strava** and turn on **Auto-upload to Strava**. If you enabled an older version that promised map-free uploads, turn it on again once after updating. Your linked account stays connected. Automatic uploads cover new Bluetooth rides, including solo rides. They leave past activities alone.

Personal Strava sends directly from the device and takes priority over a hosted connection. For hosted uploads, stay signed in through the end of the ride. Mapped uploads request **Virtual Ride** and **Only You**. Check visibility on Strava after processing. An imported GPX or steered path can reveal a sensitive start or finish even on a virtual ride.

For an individual map-free ride, turn off automatic uploads before riding and use the map switch in the Strava sheet or web FIT download. The native Garmin menu also offers **Virtual cycling without a map**.

## Where the map comes from

- Grand Prix circuits and the Nordschleife use the route geometry and venue coordinates bundled with each layout. Historical diagrams without a surveyed alignment show the simulated layout near the venue.
- Glenmore uses the 400 m oval in Calgary. Fictional roads follow the in-game geometry at fixed offshore locations in the South Pacific. Riding on after a lap continues along the road.
- GPX follows the selected direction and start offset. Free roam uses the recorded path. Keep the mapped FIT for free roam because CSV contains no coordinates.
- A stationary effort or a legacy ride without a known course has no map. History can rebuild missing built-in maps from the saved course and CSV.

## Client and server compatibility

The FIT session and lap identify cycling (2) and virtual activity (58). Mapped records carry signed latitude and longitude in FIT semicircles. Strava uploads set `sport_type=VirtualRide` and omit the stationary override for mapped rides.

Update both the app and hosted API for mapped auto-upload. A writable Strava entry in `GET /v1/connections` advertises `autoUploadWithMap`. Enable it with `POST /v1/connections/strava/auto-upload` and the linked account's ID.

```json
{"account":"123","enabled":true,"includeMap":true}
```

The response contains `autoUploadWithMap`. To disable it, set `enabled` to false. The server checks consent again when the client sends the automatic upload. Reconnecting resets consent. Rebuild the portable course catalog with the web client so circuits include their geographic origins.
