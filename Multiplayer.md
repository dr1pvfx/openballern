# Multiplayer protocol v1

The public client defaults to HTTPS and WSS at `ballern.finn.wtf`. The server binds to loopback behind a TLS reverse proxy. Plain HTTP is limited to loopback or an explicitly configured private Tailscale address. All messages are JSON, names are case-sensitive on the wire. All distances in metres, all time in seconds. Return errors as {"error":"Message"}. All keys required unless marked optional.

### Sign up and sign in

* `POST /v1/register` accepts `{"email":"alex@example.com","username":"alex","password":"...","name":"Alex"}`. Name is optional. `POST /v1/login` accepts email and password. `POST /v1/guest` takes `{}`. A successful sign-in returns HTTP 200 with `{"token":"…","id":"opaque","name":"Alex","guest":false,"username":"alex","email":"alex@example.com"}`. Guests omit email and username. See [account setup and limits](Server/README.md#account-email).
* Registration and a correct password on a pending registration return HTTP 202 with `{"verificationRequired":true,"email":"alex@example.com"}`. Submit the emailed code via `POST /v1/verify` with `{"email":"alex@example.com","code":"012345","password":"..."}`. The website also accepts `{"token":"…","password":"..."}` from the fragment of `/verify#token=…`. Verification returns the sign-in response. `POST /v1/resend` takes an email address and returns `{"ok":true}`.
* Legacy accounts without an attached email can still log in with `{"username":"alex","password":"..."}`. Use authenticated `POST /v1/email` with `{"email":"alex@example.com"}`, then submit the verification code and existing password in that same session. Confirmation revokes previous sessions, issues a new one and enables email login.
* `POST /v1/forgot` accepts `{"email":"alex@example.com"}` and returns `{"ok":true}` for known and unknown addresses. `POST /v1/reset` takes either `{"token":"…","password":"..."}` from `/reset#token=…` or `{"email":"alex@example.com","code":"012345","password":"..."}`. Success returns `{"ok":true}` and requires signing in again.
* Native requests use `Authorization: Bearer <token>`, including WebSocket upgrades. Browser clients send `X-Companion: web` on sign-in and each API request. This uses a same-origin HttpOnly cookie and omits the token from the body. An optional `X-Rider-ID` protects a browser tab against another tab switching accounts. A mismatch returns HTTP 401. `POST /v1/logout` with `{}` revokes the current credential.
* `GET /v1/me` returns the signed-in identity without the token, plus metres, ascent, seconds, ride and win counts and ranks. `GET /v1/session` returns the same fields or `{"guest":true}` without a session. `GET /v1/leaders?world=azure` returns `{"distance":[{"name":"...","value":7300}],"sprint":[{"name":"...","value":21.1}]}`. Results cover registered trainer rides. Guests may view them. See the [companion API](Server/companion.md) for private account data.

### Live rides

On WebGL and the Windows and Linux launchers, signed-in riders connect automatically on ride start. The WebSocket uses the same path and tick format as the native client. By default pass `demo=1` and offer the single subprotocol `openballern.demo.<id>` using the public rider ID returned by `/v1/session`. The server checks the exact HTTPS origin (HTTP for direct loopback development), the HttpOnly cookie and the expected rider ID. The subprotocol alone grants no access. Keep credentials out of URLs and protocol names.

The desktop launcher serves embedded assets on a random loopback port. Its browser tab presents a random per-launch capability in a custom header or second WebSocket protocol. The Go bridge verifies the exact local host, origin for writes and upgrades, and capability. It strips local cookies, authentication headers and the capability, pins the expected rider ID, and forwards only the allowed API paths to the fixed game service. The upstream HttpOnly cookie stays in the launcher’s in-memory cookie jar. For demos only, a legacy server can accept the same authenticated upgrade without selecting a protocol. The bridge selects the demo protocol on the local leg. Measured rides require the upstream server to echo the exact measured protocol. Never share the launch link.

With live power and cadence, WebGL and launcher riders may opt into the measured class on each join, including GPX and free roam. Use `demo=0` with `openballern.measured.<id>`. Reject mismatched or missing flags, guest browser sessions and incomplete GPX fingerprints. The server trusts the client’s reported source as it does for native rides. The client pauses on stale telemetry. All other browser joins use the demo class.

Joining a GPX room discloses the directional route fingerprint to the service. Signed-in clients send the virtual position with `liveMap: true`, including during pauses. Out-and-back uses the first 16 bytes of SHA-256 over `return-v1/` followed by the directional ID without its `gpx-` prefix. Joining replaces the account's previous connection. Closing the room, changing rides or finishing ends sharing. Logout revokes the socket. Rejoin explicitly after a disconnect. **Hide** filters a peer and their cheers for the current local profile.

### Free roam rooms

Signed-in clients can add a single `space` parameter to the ride URL. Use a public or coded room outside the scheduled namespace. Inform riders at sign-in that their virtual position is public and friends can join. Every active or paused tick includes `heading` in degrees clockwise from north, from 0 inclusive to 360 exclusive.

* `space=atlas` uses `world=gpx-01a71a50000000000000000000000001` for independent starts. A native friend invitation can supply another complete track ID. Send `liveMap: true`, `latitude` and `longitude`. The room map includes paused positions. The browser leaves map review contributions off.
* `space=grid` uses `world=gpx-01a71a50000000000000000000000002`. Send `gridX` east and `gridZ` south in metres. Omit geographic fields. Public grid map snapshots contain each rider’s ID, name and grid coordinates. Confirmed friends can resolve `gridX`, `gridZ` and `roamBearing` on join.
* State carries at most 12 active riders within 400 m, ordered by physical separation. Each has `range` in metres and `heading`, plus `latitude` and `longitude` on Atlas or `x` and `z` on the grid. Proximity media requires both riders within 50 m. Group pace applies to pedaling participants of the same class heading the same way within 80 m and 6 m laterally. Older clients can still exchange Atlas markers.

### Virtual courses

Use the course ID as `world` for rides, leaderboards, schedules and Companion preferences. Even courses that share scenery have separate rooms and sprint standings. The distance leaderboard counts all courses together. Lap lengths are in metres.

| World | Original course | Flat course | Rolling or hilly course |
| --- | --- | --- | --- |
| Azure Coast | `azure` 8000 | `coaststraight` 20000 | `beaconroad` 13000 |
| Suncrest Dunes | `dunes` 4000 | `desertstraight` 40000 | `oasisrollers` 7000 |
| Glacier Fjord | `fjord` 12000 | `polarstraight` 10000 | `glacierrise` 11000 |
| Alpine Divide | `alpine` 24000 | `snowline` 8000 | `summitpass` 17000 |
| Blossom Valley | `blossom` 6000 | `petalpath` 3000 | `orchardhills` 9000 |
| Copper Canyon | `canyon` 16000 | `copperflats` 25000 | `mesasteps` 10000 |
| Ember Ridge | `ember` 20000 | `lavaflow` 15000 | `cinderkick` 5000 |
| Midnight Circuit | `midnight` 10000 | `neonstraight` 5000 | `neonsprint` 2000 |

Glenmore Velodrome (`glenmore`) has 400 m laps. Its flying 200 m starts at 200 m and finishes at the lap line. Group pacing switches off from 150 m through the finish.

The [Grand Prix collection](GrandPrix.md) has 161 additional rooms by layout ID. The full Nordschleife (`gpnordschleife`, 20,832 m) and the historical Nürburgring (`gpnurburgring1`, 22,835 m) have independent timing and rider positions. For example, `gpmonza2` uses the 10,000 m combined circuit and `gpmonza7` uses the 5,793 m layout. Every configuration has separate lap records and a 250–450 m sprint. The generated distance table is in [Server/grandprix.go](Server/grandprix.go).

### Ride messages

* WS /v1/ride?world=azure&room=&band=0&demo=0 . Room optional alphanumeric up to 16 chars, uppercase, blank for public. band=1 enables stay together for opted in group. demo=1 enables demo ride with unranked results. Same public world/room shares presence for demos and regular riders.
* Client -> socket text {"type":"tick","distance":5.3,"speed":6.2,"soloSpeed":6.1,"watts":165,"rpm":88,"ascent":0.0,"bike":"terraRace","color":16733000,"paused":false} 4x/sec. distance is the cumulative course position including any join offset, ascent is cumulative from the rider’s own start, speed m/s, soloSpeed optional unaided speed, color RGB integer. Send an initial tick as soon as the connection opens. Paused includes menus. {"type":"cheer","id":"peerID"} or {"type":"finish"} before close.
* Server -> client {"type":"state","count":1,"riders":[{"id":"...","name":"...","distance":0.0,"speed":0,"watts":0,"rpm":0,"bike":"terraRace","color":0,"green":false,"demo":false}],"green":false,"pace":0.0,"leader":"","best":0.0,"last":0.0} nearby peers only, exclude self, count includes self. Green is fastest current active sprint in the room (separate demo/real competition). "pace" suggested optional target speed if banded including proportional gap correction, 0 to use local physics (no band or inactive, and from 50 m before a sprint until its finish). leader name, best seconds, last personal sprint seconds or 0. Server computes sprint gate crossings at 250–450 m on roads or 200–400 m on the velodrome with time interpolation and validity checks. Server sends {"type":"cheer","name":"...","id":"peerID"} to recipient. Save real stats on finish or disconnect, use incremental deltas on reconnect. No HR, FTP, account secrets or private library on sockets.

### Proximity voice and video

* A configured server includes `"voiceAvailable":true` in state frames. Wait for this flag on each connection. To opt in, send `"voice":true` on each unpaused tick. Omission, false, pause or three seconds without an update removes the rider from nearby media lists.
* Add `"voiceToken":true` to an opted-in tick when joining LiveKit or retrying a failed join. Only the requesting ride socket gets `{"type":"voice","url":"wss://voice.example.org","identity":"…","token":"…"}`. Allow five seconds between retries. A dropped or rate-limited request does not interrupt the ride. Discard late replies after opting out or losing the ride.
* The ticket is valid for initial connection for at most two minutes. It grants microphone and camera publication and subscription in one opaque LiveKit room per active world and room code. Each ride connection has its own random media identity. The ticket omits profile data, the GPX ID and the room code. Keep it out of logs and storage.
* Each state includes an optional `voiceID` on nearby riders. Both riders must be opted in and active within 50 metres. The usual 12-rider limit, lap wrap and linear GPX rules apply. This is a full replacement each frame. Discard missing IDs and never infer identity from display names.
* Clients join with automatic subscription off. Restrict permission to subscribe to local tracks to the current nearby identities before publishing, and subscribe only to nearby riders. Stop capture on push-to-talk release. Clear permissions, stop playback and leave media on opt-out, stale ride state or disconnect. A LiveKit ticket expiring does not disconnect an established session.

### Blocking riders

The native client keeps a persistent list of blocked rider IDs per local profile and server origin. A click on a cyclist, their name, their video or the nearby list selects their ride ID for confirmation. The room menu also includes riders visible only on the friends map. **L → Blocked** manages the list independently of voice settings.

* The same account keeps its ID across reconnects and name changes. Guest IDs only identify the current guest session. A new guest sign-in or a different account has a new ID.
* Filter blocked IDs before rendering nearby riders and map markers, calculating drafting, accepting cheers or building media subscriptions and publication permissions. Revoke active playback immediately. Unblocking allows future snapshots to restore visibility.
* New servers include the sender’s ride ID in `{"type":"cheer","id":"…","name":"…"}` and supply `leaderID` for the live sprint leader. For older servers, clients with active blocks suppress unattributed cheers and other riders’ live sprint results without an ID. Never use a display name to resolve a block.
* Blocking changes this profile’s view of the ride. It does not remove anyone from the room, change friendships or alter official results. It is not a way to hide your own course or map position from other riders.

### Local voice and block tests

Use [the media service setup](deploy/voice/README.md) with a disposable loopback game server and a loopback LiveKit instance. Select unique ports. The optional [synthetic rider](scripts/voice-probe.py) publishes silent audio and 640 × 360 video without opening a capture device. Use Python 3.11 or newer in a virtual environment with `aiohttp==3.14.5` and `livekit==1.3.0`. Set the same environment variables in two terminals, adjusting the port and room.

```sh
export OPENZWIFT_TEST_SERVER=http://127.0.0.1:18787
export OPENZWIFT_TEST_VOICE_ROOM=BLOCKTEST
export OPENZWIFT_WINDOW_TEST=1
```

On a Mac with a display, first run `scripts/heavy -- swift build --build-tests`. Once the queue is free, run `python scripts/voice-probe.py` in the first terminal. When it prints Ready, run `scripts/heavy -- swift test --skip-build --filter 'RiderBlockTests|VoiceChatTests|ClickTalkTests'` in the second. The synthetic rider leaves after two minutes. Check for zero skips and verify both directions with two Macs and physical controllers before distribution.

### Friends and scheduled rides

Use a bearer token in the game or a signed-in browser session. Responses to changes are `{"ok":true}`. Refresh the roster after a successful change. The server [documents limits and access rules](Server/README.md).

* `GET /v1/social` returns the signed-in username and the arrays `friends` and `rides`. An entry in `friends` includes username, name, status (incoming, outgoing or friend), live, liveDemo and an optional liveWorld. For shared rides, liveDistance is in metres, liveBand is group pacing, liveRoam identifies a moving map start and `liveRoutePosition` indicates a GPX rider can be joined in free roam. The field liveEvent is the authorized calendar ID. Clients should tolerate missing values. No latitude, longitude or room code appears in the list. A ride includes id, title, host, world, routeName, startsAt (Unix seconds), band, live, the caller's rsvp (host, pending, going or declined), and guests with username, name and rsvp.
* `POST /v1/friends` takes `{"action":"request","username":"alex"}`. Use accept or decline for incoming requests and remove for outgoing requests or existing friendships. Removing a friend revokes direct invitations between the two accounts.
* `POST /v1/schedule` accepts a payload such as `{"action":"create","title":"Coast loop","world":"azure","startsAt":1800000000,"band":true,"invitees":["alex"]}`. Use a future start within 365 days. Real Life schedules use a gpx- prefix and 32 lowercase hex digits. Only include the optional routeName with the host's consent. Reply with `{"action":"rsvp","id":"…","rsvp":"going"}` or use declined. The host may send `{"action":"cancel","id":"…"}`.
* `POST /v1/join` takes exactly one of `{"username":"alex"}` or `{"id":"…"}`. Resolve a fresh destination on explicit start. A schedule join marks the caller going. The response includes world, routeName, room, band, demo and distance. Keep the caller’s own power source. Apply the distance modulo lap length on a virtual loop and as absolute progress on GPX. The first sample on every socket sets a baseline. No distance, ascent or partial lap record is awarded for the offset.
* Fixed-course clients set `friends=1` on upgrade for signed-in riders. On servers advertising `publicRide: true`, signed-in ordinary rides send `publicRide: true`, `liveMap: true` and `friends: true` on ticks, including while paused. The server checks friendship at join time. A successful join returns the room code. Stale and disconnected rides are unavailable. Older clients retain their prior visibility settings.
* Scheduled rides use `friends=1` on upgrade. Only authorized friends with an active invitation can see this entry. Join by calendar ID.
* In public and coded Real Life rooms, wait for `roamJoin: true` before advertising free roam. Send `friends: true`, virtual latitude and longitude and `roamBearing` (degrees clockwise from north) together. A successful free-roam join returns `roamLatitude`, `roamLongitude` and `roamBearing` with a zero offset and group pacing off. Create an independent local track at that point. Never send a temporary free-roam track as a fixed route invitation.
* A signed-in fixed GPX client can also send `routeBearing` when the server advertises `publicRide`. An authorized friend join returns `routeLatitude`, `routeLongitude` and `routeBearing` alongside the normal course ID and offset. A rider without the file can choose to start in free roam at this point. The server does not transfer the GPX.
* Reserved schedule codes match `^OZE[A-Z2-7]{13}$`. Every connection requires the host or a going invitee, matching world and open time window from 15 minutes before until 12 hours after the start. Guests cannot join. The roster for a scheduled ride is invite-only, independent of ordinary friend visibility. Removing access or closing a room stops group play without ending local activity.

### Optional design deltas

The server advertises `"designs":true` in state frames. Only after receiving this capability may the client include a `design` string on a tick. With **Share design online** enabled the client sends the equipped cosmetics at join, after a reconnect, and on changes. Withdrawing sharing sends an empty string. Omitted values retain the previous design on the same connection. The server sends the same deltas when a rider enters view, changes a design or withdraws it. Discard cached appearances as riders leave the bounded neighbor list or the connection closes.

The portable client sends only the club bike ID, jersey color, frame paint and explicitly selected component colors on opt-in. It reads matching color fields from other riders and ignores names, images and custom geometry. Withdraw sharing by clearing the checkbox while connected.

The payload is standard base64 of UTF-8 JSON mapping [designer keys](DesignerMCP.md) to strings, up to 6144 base64 characters. It is an allowlist of cosmetics, including any printed text and custom one-bit badges. The game checks every value against the catalog and matches the frame to `bike` before building geometry. Unknown or invalid designs fall back to the stock model and jersey color. Only the server's green flag awards sprint green. This data is never added to the stats database.

### Live ride maps

Signed-in riders appear on the public map even in a coded room. Codes still group riders for nearby interactions. Scheduled rooms require an invitation. Guest map sharing remains room-scoped. Offline rides open no ride socket and send no live position. The server keeps map positions only in live memory. Other participants may record what they see. Keep socket content and query strings out of proxy logs.

* Real Life uses a WebSocket world of `gpx-` followed by the track ID (1–32 lowercase hexadecimal digits). The ID identifies the ordered route, including direction. The GPX stays on the Mac. The map shows Real Life riders across routes on the public map, including bundled courses and free roam. Nearby riders, cheers, drafting and Stay together still require the same world and room. Aggregate activity totals exclude GPX IDs and map positions.
* Built-in virtual courses map the progress already sent in each tick to the rider's position along the current lap. Their map shows public riders on the same course, without a distance limit.
* The server advertises `"liveMap":true` in state frames. Clients then send `"liveMap":true` in ticks and include `latitude` and `longitude` for Real Life. Coordinates are simulated decimal degrees, including while paused. The app never requests device GPS. The server rejects partial pairs, coordinates outside ±90° latitude or ±180° longitude, and coordinates on built-in routes.
* The server sends full `"type":"map"` snapshots of live positions every 250 ms. Real Life receives `locations` with `id`, `name`, `latitude`, `longitude` and the bare `trackID`. Built-in virtual courses receive `course` with `id`, `name` and lap `distance`. The list includes the receiving rider. Replace the previous map on each snapshot, omitting the local rider's server marker. Fresh paused riders remain visible, and markers disappear on disconnect or after three seconds without an update.
* For compatibility, older clients and servers can still use the `mapAvailable` capability and the bounded `locations` list embedded in state frames for nonempty Real Life rooms. Legacy clients must send their own coordinates to receive the list, and they stop sending coordinates when paused. Public and full virtual course maps require the current client and server.

## Real Life map improvements

For GPX and free-roam sessions with a blank room code, the server advertises `mapDemand: true` only with map review enabled, a signed-in rider and a non-demo ride. Under **Advanced options**, the rider can switch on **Help improve scenery**. This setting starts off, resets on route or room changes and at ride end, and is independent of live visibility.

Only consenting clients include `mapDemand: true` with a moving, unpaused live map tick. No additional coordinates are transmitted. Coded and scheduled rooms, guests, demos, previews and built-in worlds cannot contribute. The server requires at least 25 m of accepted movement within one zoom-14 tile. Repeated laps count once per tile per connection up to 512 tiles. Live deduplication state expires with the connection. Only aggregate counts enter the [operator improvement list](Server/Maps.md#prioritize-scenery-improvements).
