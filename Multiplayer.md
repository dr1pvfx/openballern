# Multiplayer protocol v1

The public client defaults to HTTPS and WSS at `ballern.finn.wtf`. The server binds to loopback behind a TLS reverse proxy. Plain HTTP is limited to loopback or an explicitly configured private Tailscale address. All messages are JSON, names are case-sensitive on the wire. All distances in metres, all time in seconds. Return errors as {"error":"Message"}. All keys required unless marked optional.

* POST /v1/register {"username":"alex","password":"...","name":""} name optional, blank generates a random name. POST /v1/login takes username/password. POST /v1/guest takes {}. Success returns {"token":"…","id":"opaque","name":"...","guest":false}. ID is a string.
* Authorization: Bearer <token> for all further requests, including WebSocket upgrade. POST /v1/logout {}. GET /v1/me returns {"name":"...","meters":0,"ascent":0,"seconds":0,"rides":0,"wins":0}. GET /v1/leaders?world=azure returns {"distance":[{"name":"...","value":7300}],"sprint":[{"name":"...","value":21.1}]}. Distance global metres and sprint per world seconds, both restricted to registered real rides. Guests may view.
* WS /v1/ride?world=azure&room=&band=0&demo=0 . Room optional alphanumeric up to 16 chars, uppercase, blank for public. band=1 enables stay together for opted in group. demo=1 enables demo ride with unranked results. Same public world/room shares presence for demos and regular riders. Worlds and lap lengths are azure 8000, dunes 4000, fjord 12000, alpine 24000, blossom 6000, canyon 16000, ember 20000, midnight 10000.
* Client -> socket text {"type":"tick","distance":5.3,"speed":6.2,"soloSpeed":6.1,"watts":165,"rpm":88,"ascent":0.0,"bike":"terraRace","color":16733000,"paused":false} 4x/sec. distance is the cumulative course position including any join offset, ascent is cumulative from the rider’s own start, speed m/s, soloSpeed optional unaided speed, color RGB integer. Send an initial tick as soon as the connection opens. Paused includes menus. {"type":"cheer","id":"peerID"} or {"type":"finish"} before close.
* Server -> client {"type":"state","count":1,"riders":[{"id":"...","name":"...","distance":0.0,"speed":0,"watts":0,"rpm":0,"bike":"terraRace","color":0,"green":false,"demo":false}],"green":false,"pace":0.0,"leader":"","best":0.0,"last":0.0} nearby peers only, exclude self, count includes self. Green is fastest current active sprint in the room (separate demo/real competition). "pace" suggested optional target speed if banded including proportional gap correction, 0 to use local physics (no band or inactive, and 200-450 m lap to allow fair sprint). leader name, best seconds, last personal sprint seconds or 0. Server computes sprint gate crossings at 250m-450m per lap with time interpolation and validity checks. Server sends {"type":"cheer","name":"...","id":"peerID"} to recipient. Save real stats on finish or disconnect, use incremental deltas on reconnect. No HR, FTP, account secrets or private library on sockets.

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

These requests use the account bearer token. Responses to changes are `{"ok":true}`. Refresh the roster after a successful change. The server [documents limits and access rules](Server/README.md).

* `GET /v1/social` returns the signed-in username and the arrays `friends` and `rides`. An entry in `friends` includes username, name, status (incoming, outgoing or friend), live, liveDemo and an optional liveWorld. A ride includes id, title, host, world, routeName, startsAt (Unix seconds), band, live, the caller's rsvp (host, pending, going or declined), and guests with username, name and rsvp.
* `POST /v1/friends` takes `{"action":"request","username":"alex"}`. Use accept or decline for incoming requests and remove for outgoing requests or existing friendships. Removing a friend revokes direct invitations between the two accounts.
* `POST /v1/schedule` accepts a payload such as `{"action":"create","title":"Coast loop","world":"azure","startsAt":1800000000,"band":true,"invitees":["alex"]}`. Use a future start within 365 days. Real Life schedules use a gpx- prefix and 32 lowercase hex digits. Only include the optional routeName with the host's consent. Reply with `{"action":"rsvp","id":"…","rsvp":"going"}` or use declined. The host may send `{"action":"cancel","id":"…"}`.
* `POST /v1/join` takes exactly one of `{"username":"alex"}` or `{"id":"…"}`. Resolve a fresh destination on explicit start. A schedule join marks the caller going. The response includes world, routeName, room, band, demo and distance. Keep the caller’s own power source. Apply the distance modulo lap length on a virtual loop and as absolute progress on GPX. The first sample on every socket sets a baseline. No distance, ascent or partial lap record is awarded for the offset.
* Set `friends=1` on WebSocket upgrade to share an ordinary ride with confirmed friends. The optional boolean `friends` in a tick updates that choice. Account rides default to hidden. Paused and stale sockets are unavailable. A live join discloses the room code. Turning sharing off cannot recall codes already distributed.
* Reserved schedule codes match `^OZE[A-Z2-7]{13}$`. Every connection requires the host or a going invitee, matching world and open time window from 15 minutes before until 12 hours after the start. Guests cannot join. The roster for a scheduled ride is invite-only, independent of ordinary friend visibility. Removing access or closing a room stops group play without ending local activity.

### Optional design deltas

The server advertises `"designs":true` in state frames. Only after receiving this capability may the client include a `design` string on a tick. With **Share design online** enabled the client sends the equipped cosmetics at join, after a reconnect, and on changes. Withdrawing sharing sends an empty string. Omitted values retain the previous design on the same connection. The server sends the same deltas when a rider enters view, changes a design or withdraws it. Discard cached appearances as riders leave the bounded neighbor list or the connection closes.

The payload is standard base64 of UTF-8 JSON mapping [designer keys](DesignerMCP.md) to strings, up to 6144 base64 characters. It is an allowlist of cosmetics, including any printed text and custom one-bit badges. The game checks every value against the catalog and matches the frame to `bike` before building geometry. Unknown or invalid designs fall back to the stock model and jersey color. Only the server's green flag awards sprint green. This data is never added to the stats database.

### Live ride maps

Online rides share simulated positions as part of the ride. Public riders are visible in the public room. Private room codes restrict the audience to that room, and scheduled rooms require an invitation. Offline rides open no ride socket and send no live position. The server keeps map positions only in live memory. Other participants may record what they see. Keep socket content and query strings out of proxy logs.

* Real Life uses a WebSocket world of `gpx-` followed by the track ID (1–32 lowercase hexadecimal digits). The ID identifies the ordered route, including direction. The GPX stays on the Mac. The map shows Real Life riders across routes within a room, including bundled courses and free roam. Nearby riders, cheers, drafting and Stay together still require the same world and room. Aggregate activity totals exclude GPX IDs and map positions.
* Built-in virtual courses map the progress already sent in each tick to the rider's position along the current lap. Their map shows every rider on the same course and in the same room, without a distance limit.
* The server advertises `"liveMap":true` in state frames. Clients then send `"liveMap":true` in ticks and include `latitude` and `longitude` for Real Life. Coordinates are simulated decimal degrees, including while paused. The app never requests device GPS. The server rejects partial pairs, coordinates outside ±90° latitude or ±180° longitude, and coordinates on built-in routes.
* The server sends full `"type":"map"` snapshots of live positions every 250 ms. Real Life receives `locations` with `id`, `name`, `latitude`, `longitude` and the bare `trackID`. Built-in virtual courses receive `course` with `id`, `name` and lap `distance`. The list includes the receiving rider. Replace the previous map on each snapshot, omitting the local rider's server marker. Fresh paused riders remain visible, and markers disappear on disconnect or after three seconds without an update.
* For compatibility, older clients and servers can still use the `mapAvailable` capability and the bounded `locations` list embedded in state frames for nonempty Real Life rooms. This format requires both participants to send coordinates and omits paused positions. Public, paused and full course maps require the current client and server.
