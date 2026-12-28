# openballern multiplayer server

One Go process serves the [native client protocol](../Multiplayer.md) over HTTP and WebSockets. A server instance owns its accounts, leaderboards and live rooms. Riders see the same results when they use the same server.

Production uses [PostgreSQL and a private object directory](../deploy/POSTGRES.md). Local installations default to SQLite and inline attachments. The HTTP API is shared.

## Run locally

Use a [patched Go release](https://go.dev/doc/devel/release) from version 1.26 onward. Run these commands from `Server/`. The SQLite driver is pure Go.

```sh
mkdir -p ../dist
go build -trimpath -buildvcs=false -o ../dist/openballernd .
state=$(mktemp -d)
../dist/openballernd -listen 127.0.0.1:8787 -db "$state/openballern.db" -site ../Website
```

Open [the game website](http://127.0.0.1:8787/) or [create a local rider](http://127.0.0.1:8787/signup). See `http://127.0.0.1:8787/status` for the status page or `/health` for JSON health and the aggregate connection count. Both are public. The macOS development helper `scripts/server.sh start` starts a loopback listener for the current login. For a permanent installation, replace the temporary directory with a private, persistent directory on a local disk. Start with the same absolute database path after every restart. Keep the database, sidecars and backups outside the repository.

For an x86-64 Linux host, build from the same directory with

```sh
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -buildvcs=false -o ../dist/openballernd .
```

## Local rooms on Windows

Windows x64 can run the local SQLite server and serve the staged browser ride without WSL. Use a private, user-owned folder on a local disk. Keep the database outside the website. From the repository root in PowerShell, after staging the complete website with its matching `ride` bundle, run

```powershell
$state = Join-Path $env:LOCALAPPDATA "openballern"
New-Item -ItemType Directory -Force -Path $state | Out-Null
Push-Location Server
try {
    go build -trimpath -buildvcs=false -o "$state\openballernd.exe" .
    if ($LASTEXITCODE -ne 0) { throw "Server build failed" }
} finally {
    Pop-Location
}
& "$state\openballernd.exe" -listen 127.0.0.1:8787 -db "$state\local-riders.db" -site Website
```

Open [local signup](http://127.0.0.1:8787/signup) and then [the ride](http://127.0.0.1:8787/ride/). For a launcher on this same machine use `ride-windows-amd64.exe -test-port 8787`. Test launchers use temporary local preferences. The server persists accounts, activities and inline ride attachments in SQLite.

The separate `-files` object store needs Unix directory permissions, locking and sync. Windows rejects that option before accessing the object directory. Keep an existing external-file database with its original Unix server and file store. Use the Linux deployment for public hosting.

## Public HTTPS deployment

Keep one server process per database. Run under a dedicated unprivileged user, with the read-only public site separate from the private writable database. The example uses an existing mode-0700 state directory. Set a service umask of 0077. The service defaults to plain HTTP on `127.0.0.1:8787`.

```sh
openballernd -trust-proxy -site /srv/openballern/site -db /var/lib/openballern/global.sqlite
```

Terminate HTTPS and WSS at one trusted reverse proxy on the same host. Forward all paths unchanged. Preserve Host, Authorization and the WebSocket upgrade on `/v1/ride`. Use HTTP/1.1 upstream and allow idle sockets for at least 60 seconds. Keep URLs with query strings, authorization headers and request bodies out of access, error and tracing logs. Keep the backend port off the public network.

For example, the following [Caddy reverse proxy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) directive belongs inside a site block.

```caddyfile
reverse_proxy 127.0.0.1:8787 {
    header_up X-Forwarded-For {remote_host}
}
```

The proxy must replace [X-Forwarded-For](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/X-Forwarded-For) with the actual client IP or append the connecting IP last. With `-trust-proxy`, only direct loopback connections may supply that final IP. Earlier entries are ignored. Invalid or absent values fall back to the socket address. Enable the flag only on a host where local processes are trusted. Additional proxies or CDNs need verified client-IP handling at the trusted edge. Without the flag, all connections from a shared proxy count against one address.

### Website and download

The optional `-site` points to a real directory containing only public files. Copy the contents of `Website/` there. The server exposes the index, [Atlas coverage](Maps.md#coverage) at `/atlas`, `/connections` (from `connections.html`), `style.css`, `ride.js`, favicons and supported media, font, script and style files under `/assets/`. The `/signup`, `/login`, `/verify`, `/reset` and `/companion` pages share `companion.html`. The built-in garage catalog is available at `/assets/catalog.json`. It rejects directory listings, dotfiles and symbolic links. Serve scripts and styles from the same origin. The embedded `/status` page and `/health` work without a website.

The opt-in [browser ride](../Platforms/README.md) is served at `/ride/`. Stage the generated bundle under `ride/` in the site directory. Only its document allows WebAssembly compilation. The release packager takes `OPENBALLERN_RIDE_BUNDLE` pointing at the tested export.

For local downloads place `openballern-macOS-arm64.zip` at the site root. Publish a finished archive by atomic rename to that exact filename. `GET` and `HEAD` on `/download` support HTTP byte ranges. With no local archive they redirect to the matching asset on GitHub release `v0.2.5-alpha.6`. Update the fallback tag in `site.go` before shipping a new release. The service opens its site root once, so restart after replacing the directory itself.

### Optional LiveKit voice and video

Run LiveKit alongside the game server using the [deployment instructions](../deploy/README.md). Set `LIVEKIT_URL` to the public WSS origin, such as `wss://voice.example.org`, and set the matching `LIVEKIT_API_KEY` and `LIVEKIT_API_SECRET` on the Go service. Use a dedicated secret of at least 32 bytes. Keep the secret outside the site and client. For local development only, loopback accepts `ws://127.0.0.1:7880` and a development key pair. Unset all three to disable the feature. Partial or invalid settings disable voice and produce a startup warning. The ride service continues to run.

The [ride protocol](../Multiplayer.md#proximity-voice-and-video) issues [LiveKit join tickets](https://docs.livekit.io/frontends/reference/tokens-grants/) over an authorized ride socket, including guest sockets. A random media room belongs to one active world and room code and is discarded when the last ride socket leaves. The Go service sends consenting clients the current media identities of riders within 50 metres. The clients use this list for publication permissions and selective subscriptions. LiveKit handles the media traffic. The ride database stores no tickets, media or voice settings.

Proximity follows rider-reported distance. A modified client can misreport its position and nearby riders can record what they receive. Other LiveKit participants in the same room can see opaque participant and track metadata. Use scheduled rooms to limit ride membership. Monitor media capacity independently of the game's socket limits.

See [local media and blocking tests](../Multiplayer.md#local-voice-and-block-tests).

### Account email

The service reads the encrypted mail login through [systemd credentials](../deploy/README.md#account-email). It rejects plaintext SMTP login variables. Keep the service identity separate from the recovery key. Only the following non-secret settings may be overridden in the unit.

| Variable | Default |
| --- | --- |
| `APP_URL` | `https://ballern.finn.wtf` |
| `SMTP_HOST` | `mail.finn.wtf` |
| `SMTP_PORT` | `465` with implicit TLS. Other ports require STARTTLS. |
| `SMTP_FROM` | `openballern <login address>` |

For self-hosting, configure the public HTTPS origin and your own mail service before enabling registration. The server builds links using the configured origin. Keep passwords, cookies, mail codes, tokens and request bodies out of logs. No SMTP credentials are bundled.

Without SMTP, public registrations, adding an email address behind a proxy and password recovery return HTTP 503. Existing sign-ins and guests still work. For local testing, only direct loopback requests to a loopback host without `-trust-proxy` or forwarding headers can register or add an email immediately. Use a disposable test database for this mode. Keep development accounts separate from production.

## Hardware support tickets

The [native MCP workflow](../HardwareSupport.md) submits versioned JSON to `POST /v1/hardware-support` after the rider confirms the upload in the app. The endpoint accepts a valid native member or guest session and applies per-session and per-address intake limits. It stores the complete package privately in the server SQLite database and returns `{"ticketID":"<uuid>"}`. An identical retry with the same ID returns the same receipt. A different package reusing the ID returns HTTP 409.

Run these queries as an operator with access to the private SQLite file. The first lists recent tickets, and the second exports one complete package by receipt ID. Use the actual database path and ticket ID.

```sh
sqlite3 -readonly -header -column /var/lib/openballern/global.sqlite \
  "SELECT id, datetime(received_at,'unixepoch') AS utc, json_extract(package,'$.model') AS model FROM hardware_support_tickets ORDER BY received_at DESC LIMIT 50;"
sqlite3 -readonly /var/lib/openballern/global.sqlite \
  "SELECT package FROM hardware_support_tickets WHERE id = 'E179B183-C898-4801-902F-A1C08D94B0CB';"
```

Ticket storage contains the receipt ID, submission time and report. Keep packages and any exports private. Review sample data and free-text notes before using excerpts in a public issue or commit. Apply the server's retention and backup procedures to these reports.

## Connected apps

Serve `Website/` with `-site` and open `/connections` on the same origin. Sign in with an openballern account. Each authorization opens a provider tab. Approve access, then return to the first tab. Use **Refresh** if necessary. Connect and disconnect are independent for each provider. Signing out ends the browser session and leaves the connections available to the same account on the Mac. Guests cannot manage links or upload.

On Mac, choose **History → Connected apps** to link an account before riding. After granting Strava upload permission, enable **Auto-upload to Strava** on the website or in the app. Consent starts off and stays with the encrypted grant across token rotation. Disconnecting clears it. While signed in from start to finish, the Mac sends a FIT after each new Bluetooth ride saves, including solo rides. Existing auto-upload settings carry over. New uploads include [simulated route coordinates](../FIT.md) when available. **Personal Strava** auto-upload, if enabled, takes precedence on that device. The Companion file backup setting is separate.

For an individual upload, choose **Share → Connected apps** from History or the ride summary. Use the same server and account as on the website. **Manage connections** opens its website without passing any credentials in the link. After linking, choose **Refresh** on the Mac and select **Upload** beside one destination. Use **Check status** for a pending job. **Share → Strava on this device** still supports the personal Strava setup. These options work independently, so check the provider before sending the same ride another way.

Providers are disabled by default. Manual import links and the group calendar work without provider credentials. For hosted connections, set these environment variables on the server only. The supplied systemd units read them from `/etc/openballern/connections.env`. Keep that file private.

- `OPENBALLERN_ORIGIN` is the canonical HTTPS origin without a path. Plain HTTP is accepted only for localhost, 127.0.0.1 and ::1 development. Keep the port if nonstandard. The proxy must preserve the host.
- `OPENBALLERN_CONNECTION_KEY` is 32 random bytes in standard base64. Generate it once with `openssl rand -base64 32`. Back it up separately from the database. Keep it stable across restarts. Losing it requires disconnecting the unreadable links, revoking app access with the providers and reconnecting.
- For each enabled service set both `<PREFIX>_CLIENT_ID` and `<PREFIX>_CLIENT_SECRET` from its own registered OAuth application. Register the exact origin plus callback path below. For Strava set the authorization callback domain to the website host. Missing pairs or invalid shared configuration with an enabled service stop startup.

| Service | Prefix | Callback path | Authorization |
| --- | --- | --- | --- |
| [Strava](https://developers.strava.com/docs/authentication/) | `OPENBALLERN_STRAVA` | `/v1/connections/strava/callback` | `activity:read` for routes and `activity:write` for uploads. Check the application's athlete capacity before inviting others. |
| [Intervals.icu](https://forum.intervals.icu/t/intervals-icu-oauth-support/2759) | `OPENBALLERN_INTERVALS` | `/v1/connections/intervals/callback` | [Apply for approval](https://intervals.icu/oauth/apply) first. Use a confidential client with `ACTIVITY:WRITE` and S256 PKCE. |
| [Ride with GPS](https://ridewithgps.com/api/v1/doc/authentication) | `OPENBALLERN_RIDEWITHGPS` | `/v1/connections/ridewithgps/callback` | Standard read and modify permission. The service uses trip upload and task status. |

Keep secrets out of client builds, website files, shell history, logs and source control. Configure a dedicated application for each service and environment. A browser starts the flow with an authenticated POST. The server requires the matching browser cookie, provider, single-use state and a live session within ten minutes. It stores the external account ID and encrypts access and refresh tokens with AES-256-GCM bound to that account, provider and rider. One external account can belong to one openballern account per server. Disconnect removes credentials and receipts locally even if upstream revocation fails. In that case also remove access in the provider's settings.

### Re-ride a Strava activity

On **Connections → Training apps**, connect Strava and approve activity access. Upload permission is optional. For an existing upload-only connection, disconnect and reconnect to grant access. Choose **Browse rides**, then **Save route** beside an outdoor ride. On the Mac, sign in with the same account and open **Online → Companion → Routes → Use route**. Refresh the list if it was already open.

The website requests `activity:read`, which excludes private activities and hidden map sections. **Browse rides** reads summaries in pages. Saving a selection requests its coordinates and elevation, then saves a private Companion route with the same size, length, duplicate and storage checks as other routes. This does not add a completed ride, submit a map for processing or retain the activity's sensor streams. Saved routes remain in the library after disconnecting. Remove them separately in Companion.

If **Unavailable on this server** appears, the operator needs to configure the provider above. The Mac app also offers **Ride setup → Real Life → Strava rides** with a personal [Strava API application](https://www.strava.com/settings/api) and `localhost` as callback domain. This separate connection stores credentials per rider in Keychain. Private activities and hidden map sections require an explicit opt-in on this device. **Import** adds a route to **Saved** for all local profiles. Preview the map, then choose **Use route**. For a GPX exported from Garmin Connect or Strava, choose **Real Life → Import GPX**.

### Connection and upload protocol

Native clients use the registered rider's bearer token. The website sends the existing session cookie with `X-Companion: web` and `X-Rider-ID`. `GET /v1/connections` returns a `providers` array with `id`, `name`, `available`, `connected` and `account`. An unlinked destination has an empty account ID. On the website, POST an empty JSON object to `/v1/connections/{provider}/connect` for an authorization URL or `/v1/connections/{provider}/disconnect` to remove access.

For Strava, POST `{"readRides":true}` to the connect endpoint to request both scopes. The provider status includes `readRides` when authorized and `importOnly` when uploads are disabled. POST the linked `account` and a one-based `page` to `/v1/connections/strava/rides`. Each entry in `rides` has a name, local date, distance in meters and an opaque `selection` valid for 20 minutes. Use `more` to enable the next page, including when a page contains no eligible rides. POST the `account` and `selection` to the same endpoint to save the route.

A writable Strava connection includes a boolean `autoUpload` in the provider list. To update it, POST `{"account":"123","enabled":true}` or the corresponding false value to `/v1/connections/strava/auto-upload` with the current athlete ID. Omitted settings, import-only grants and changed accounts cannot enable uploads. Automatic submissions must include `X-Openballern-Auto-Upload: 1`. The server rechecks consent before accepting the file.

Only send a ride after explicit selection or an active Strava opt-in. POST multipart fields `file` (one FIT up to 8 MiB), `name` (1–200 characters) and `account` (the selected provider's linked ID) to `/v1/connections/{provider}/uploads`. The server passes through the entire file in memory. It can contain heart rate and location, including simulated starts and finishes. The Mac connected-app export includes the simulated map by default when available. [Strava uploads](https://developers.strava.com/docs/uploads/) request `sport_type=VirtualRide` and Only Me visibility, keep the map visible and include “Recorded with openballern · https://ballern.finn.wtf” in the activity description. Check the destination's privacy settings before sharing. Automatic uploads require a separate opt-in.

The result includes `status` of `complete`, `duplicate` or `processing`, with optional `activityURL` and `uploadID`. For processing, check `GET /v1/connections/{provider}/uploads/{uploadID}` after at least two seconds. A terminal processing failure returns HTTP 422. Check the provider before retrying an ambiguous failure. A repeated file returns the existing receipt while it is retained. The server keeps a file digest, job ID, status and activity link for seven days, without storing the FIT file or title. Four operations may run concurrently, one per account and destination. Each account can start ten uploads in a burst, replenishing one per minute.

### Group calendar

Signed-in riders can subscribe to the titles and UTC start times of rides they host or have accepted. `GET /v1/calendar` reports whether a private link is active. POST `{"action":"rotate"}` there to create or replace it. The response includes the path to `/calendar.ics` with a random read-only key, shown once. Subscribe to the full URL in a calendar client. Anyone holding that URL can see the feed. Keep query strings out of logs. Only the digest is stored. POST `{"action":"revoke"}` to stop future access. Replacing or revoking a link cannot erase events already copied by subscribers. The feed excludes room codes, routes, guest lists, pending invitations and declined rides. Entries expire twelve hours after their start.

### Local verification

From `Server/`, run `../scripts/heavy -- go test ./...` for provider fixtures. With Playwright on the Node module path and Chrome installed, run `../scripts/heavy -- go test -tags browsertest -count=1 -run TestConnectionWebsite` to exercise the page against a disposable loopback server and SQLite database. This intercepts Strava authorization, token exchange, upload, processing and revocation. No real provider account is used.

## Accounts and privacy

- New accounts use an email address and a password of at least 12 characters and at most 128 UTF-8 bytes. Choose a case-insensitive username of 3–24 ASCII letters, numbers or underscores. Usernames can be discovered through registration and friend requests. A blank display name generates a random nickname. Display names accept up to 30 printable Unicode characters after trimming, excluding the @ sign. Email addresses are lowercased and private.
- A registration becomes active after confirming the chosen password with the email link or code. Verification links last 24 hours. Resending keeps earlier unexpired links valid until one succeeds. Password-reset links last one hour and only the newest works. The newest six-digit code also works for 15 minutes, with a five-attempt limit. Request a fresh code after a server restart. Resetting the password revokes existing sessions and ride sockets.
- Upgrades add `account_emails` and `auth_challenges` alongside existing accounts. Riders with an old username-only account can use `/login#legacy` with their existing password and add their email in the same browser. Linking requires the current password and replaces all earlier sessions. Once linked, sign in with email. IDs, prior credits, friendships and scheduled rides are preserved.
- Passwords use [Argon2id](https://pkg.go.dev/golang.org/x/crypto/argon2) with an independent 16-byte salt, 32 MiB of memory, three passes, one lane and a 32-byte result. Four simultaneous hash workers bound active hashing. See the [OWASP password storage guidance](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html).
- Native sign-in returns a 32-byte random bearer credential encoded as unpadded URL-safe base64. The browser uses a same-origin HttpOnly, SameSite=Lax cookie with a Secure flag outside direct loopback development. The [authentication protocol](../Multiplayer.md) covers both. Only its SHA-256 digest goes into SQLite. Sessions expire in 30 days, up to eight per account. Logout and session eviction also disconnect a socket using that credential.
- Guest identities and session digests live only in memory. Guest access expires after 12 hours or a server restart. Guest and demo results have no persistent credit. IP and account rate counters are temporary in memory.
- A rider shares their opaque ID, nickname, distance, speed, power, cadence, bike, jersey color, demo flag and sprint status with nearby riders. With **Share design online** enabled, nearby riders also see the equipped kit, including its text and badge masks. The service relays design changes in memory and keeps account totals and per-world sprint bests. The separate [companion API](companion.md) stores private profile and garage settings, workouts, plans, GPX routes and ride archives when riders save or sync them. Archives can contain precise coordinates and heart rate. Protect the database and backups accordingly. Registered results in private rooms still contribute to global standings. Everyone signed in, including guests, can read the displayed names and values on the top-25 leaderboards. Use a display name suitable for public view.
- Signed-in ordinary rides and workouts appear on the public map, including rides with a room code. Each built-in world has a course map. GPX courses and free roam share one real-world map. A code still groups road riders, chat and pacing. Invite-only events stay on their own maps. Paused riders stay visible while their clients send fresh positions. The server discards map positions on disconnect or after three seconds without an update. Keep socket content and query strings out of proxy logs. [Live map protocol](../Multiplayer.md#live-ride-maps)

## Friends and scheduled rides

These endpoints require a signed-in account using a native bearer token or a web session. A guest receives HTTP 403. Usernames are case-insensitive. Successful changes to friends or the calendar return `{"ok":true}`.

| Request | Behaviour |
| --- | --- |
| `GET /v1/social` | Returns the account username, friends and the calendar. Friends have status `incoming`, `outgoing` or `friend`. Each calendar entry lists the host, invited usernames, display names and their replies. Only the host and invitees see this list. |
| `POST /v1/friends` | Send a username and one action from `request`, `accept`, `decline` or `remove`. Only the recipient can accept or decline. Remove withdraws an outgoing request or ends a friendship. |
| `POST /v1/schedule` | Use `create` with title, world, startsAt (Unix seconds), band, invitees and an optional GPX routeName. For `rsvp` send id and rsvp set to `going` or `declined`. Only the host can send `cancel` with the id. |
| `POST /v1/join` | Send either a friend username or a scheduled ride id. The response includes world, routeName, room, band, distance in metres and the active rider's demo flag. Query again at ride start for a fresh offset. |

The server advertises `publicRide: true` in state frames for signed-in ordinary rides. Current clients return this flag on each tick to publish the rider on the public map and allow confirmed friends to join, including during pauses. A session must send a fresh tick within three seconds. Room codes stay out of public map frames and friend lists. Removing a friend prevents further friend lookups. A previously shared ordinary room code still works.

The portable grid uses `space=grid` and sends virtual X and Z coordinates with a heading. Public grid riders receive a separate `grid` list of IDs, names and virtual coordinates. Grid rides never send geographic coordinates.

Joining by username returns the rider's room code, distance and pacing setting. Free roam uses the current virtual position and `roamBearing` in degrees, even with a blank room code. On fixed routes, send `routeBearing` with the current `liveMap` coordinates. Then `/v1/social` includes `liveRoutePosition: true` and the authorized join response includes `routeLatitude`, `routeLongitude` and `routeBearing`. A rider without the matching GPX can start free roam at this point. Only the current virtual point is relayed. No route file or physical GPS reading is needed. Tile demand reporting still requires a separate `mapDemand` flag.

Older clients without public ticks keep their room maps and their `friends=1` WebSocket or `friends` tick setting. Guest rides and scheduled events ignore the public flag. An invited rider can appear to eligible friends in the event with `friends=1` at connection time.

Scheduled rides open 15 minutes before the start and close 12 hours after it. Joining by ID automatically sets the attendee's RSVP to going. A participant can join without the host. A late arrival starts at the active host's current distance, the earliest active participant's distance if the host is away, or zero when the room is empty. The first tick is a baseline. Only subsequent valid movement earns credit.

Scheduled room codes match `^OZE[A-Z2-7]{13}$`. Every socket connection needs the correct world and an authorized host or attendee marked going. Joining by friend username also requires an invitation when the friend is in a scheduled room. Declining disconnects that attendee. Removing a friend revokes invitations directly between that pair, including access to their active scheduled rides. Cancelling disconnects everyone.

Scheduled GPX rides store the route fingerprint (`gpx-` followed by 32 lowercase hexadecimal digits) and optional display name. Each participant needs the matching track locally. The server receives no GPX file or coordinates when scheduling. Live positions are visible to eligible riders in the scheduled room. On first startup the server adds three tables and indexes for friendships, schedules and invitations to the existing SQLite database. Cancellation deletes the schedule and invitations, and a minute-by-minute cleanup removes expired entries.

## Live riding and scoring

The socket accepts one connection per identity. A newer connection replaces the previous one. Send the first tick promptly to start snapshots. The server sends four updates per second with at most 12 other riders within 400 metres around the lap, including across its seam. Room count includes the recipient and paused riders. Demo riders share presence with other riders. The sprint leader and group pace are computed separately for each category.

Public virtual loops automatically include simulated cyclists. They ride a mix of steady and interval sessions, slowing on climbs and coasting on fast descents. Everyone on the loop sees the same field. The first tick starts the simulation and the last disconnect discards it. Enter a room code to ride without bots. Scheduled rides, GPX and free roam also stay bot-free.

On `state.riders`, a simulated cyclist has `bot: true`, `demo: true`, a stable course-specific ID and a name such as **Bot · Emi Mori**. The prefix keeps bots identifiable on older clients. Connected riders take priority within the 12 nearby slots. Bots have no accounts or media identities. They never cheer, affect the **Stay together** group speed, earn results or appear on the live map, in friend lists, in the room count or in server activity totals.

A yellow-jersey pacer leads each group of four to six bots. The first group starts within view and others ride at different efforts around the loop. Select **Join pacer** to close the gap gradually while you pedal. **Leave pacer** returns to solo pacing immediately. Joining preserves the current ride, workout and distance. Assistance stops when you stop pedaling and through timed sprints. Riders using **Stay together** or taking a fitness test keep their existing controls.

* For a nearby group, the leader has `bot: true` and `pacer: true` in the rider list. The optional `state.pacer` object contains `id`, `name`, `speed` in metres per second, `gap` in metres (positive ahead), `size` including the leader and `joined`. Offers cover 40 m behind to 100 m ahead.
* After a rider opts in, send the offered ID as `pacerID` on each tick. Use `state.pace` only for a matching, joined pacer. The server allows up to 160 m of separation while following and caps the speed correction at 2.5 m/s. Omit the ID to leave. Clear the selection when the group disappears, the leader is hidden or the socket closes. Joining another pacer takes a new selection.

GPX routes use a linear distance with no sprint or lap seam. Only riders on the same route in the same room affect nearby riders, cheers and group speed. Full map snapshots travel separately from road frames. Legacy room markers on road frames are limited to 64 riders. GPX rides only contribute to aggregate activity totals.

The optional tick field `soloSpeed` is the unaided speed in metres per second. Values outside (0, 45] fall back to actual speed for group pacing. Opted-in moving riders contribute to a mean unaided speed and circular group centre. The correction is capped at ±2.5 m/s. A solitary rider, an ambiguous centre or entry into the neutral zone disables assistance. On roads this spans 200–450 m each lap. On Glenmore Velodrome it spans 150–400 m.

The server interpolates the sprint crossings on its own clock, at 250 and 450 m on road courses or 200 and 400 m on Glenmore Velodrome. A pause, gap over three seconds, implausible movement, assisted speed reported inside the segment, no power throughout the segment or inconsistent integrated speed invalidates the attempt. The fastest active result in the room earns green. A registered rider earns a win by beating another active registered rider's valid time and taking the lead, at most once per ride. Solo times can establish a personal best. Measurements still depend on honest clients and do not authenticate a physical trainer.

`GET /v1/me?world=azure` includes `distanceRank` and `sprintRank`. Zero means unranked. Ties share rank. `GET /v1/leaders?world=azure` returns the top 25 by total distance and by sprint time in the selected world. Both endpoints default to Azure.

## Storage and service limits

PostgreSQL uses a bounded pool and retries explicit transaction aborts. The health endpoint checks database connectivity. Standalone mode uses one [SQLite](https://pkg.go.dev/modernc.org/sqlite) WAL connection to serialize transactions. The room loop queues aggregate changes for a separate writer. A socket's first cumulative sample establishes the baseline. Only subsequent plausible active deltas earn credit. A reconnect to the same room within two minutes with nondecreasing distance preserves ride and win counts. Distance covered while disconnected is omitted.

The server checkpoints every 30 seconds, on sprint improvements, at disconnect and on finish. Explicit finish waits for the queued commit. SIGTERM or Ctrl-C drains pending activity. An abrupt shutdown can lose work since the last checkpoint. SQLite uses NORMAL synchronous mode. If a batch still fails after retries, the process reports HTTP 503 at `/health` until restart. Check disk health and free space. Failed batches may be lost.

For PostgreSQL and file recovery see the [snapshot guide](../deploy/POSTGRES-RECOVERY.md). For an inline SQLite backup, stop the service cleanly before copying the database and any remaining WAL sidecar together, or use SQLite's online backup facility. Restrict access to all copies. A restored database also restores the saved session digests and expiry dates.

| Limit | Setting |
| --- | --- |
| Registration and login | 12 per IP, refill 12 per minute. 8 per email or legacy username, refill 4 per minute. Registration also has a burst of 8 per IP, refill 1 every 2 minutes |
| Account emails | 8 per IP, refill 1 per minute. 3 per recipient, refill 1 per 3 minutes. Up to 4 simultaneous deliveries |
| Guest creation | Burst of 30 per IP, refill 1 every 10 seconds. Up to 50,000 active guest tickets |
| Account API | Burst of 100 authenticated API requests per IP, including guest tokens, refill 12 per second. Burst of 30 per identity, refill 4 per second |
| Friend requests | 128 relationships including pending requests per account. Request burst of 20, refill 4 per minute |
| Calendar | 16 current or upcoming rides per account including invitations. Up to 32 invited friends per ride. Schedule up to 365 days ahead |
| Connections | 1,024 concurrent rides (`-max-riders`), 64 per IPv4 address or IPv6 /64 (`-max-per-ip`). Each source can attempt a burst of 32 joins, refill 1 per second |
| HTTP | 128 concurrent short requests, at most 24 archive downloads. The health endpoint stays separate |
| Designs | 4 equipment changes per connection, refill 1 every 2 seconds. Withdrawing a design is always allowed |
| Input | 2 KiB account JSON, 8 KiB socket messages including optional design data, burst of 24 socket messages then 12 per second |
| Backpressure | One snapshot and four notices (cheers or media tickets) queued per rider, four-second write deadline |
| Media tickets | Burst of 2 per ride socket, refill 1 every 5 seconds. Excess requests are ignored |
| Heartbeat | Ping every 15 seconds, remove after 32 seconds without a tick |
| Cheers | At most one per sender every two seconds, same world and room within 400 metres |

## Verify

Use disposable PostgreSQL databases for integration tests. Set `OPENBALLERN_TEST_POSTGRES` to a test URL with schema creation permission and `OPENBALLERN_TEST_POSTGRES_RUNTIME` to a restricted role in that database. Each test creates and drops its own schema. Run the same suite with the variables unset to verify SQLite.

```sh
go test ./...
go test -race ./...
OB_STORAGE_RIDERS=1000 go test -run '^TestStorageBurst$' -count=1 -v
go vet ./...
OZ_LOAD_RIDERS=3000 go test -run '^TestLoopbackScale$' -count=1 -v -timeout=90s
OZ_LOAD_DESIGNS=1 OZ_LOAD_RIDERS=3000 go test -run '^TestLoopbackScale$' -count=1 -v -timeout=90s
```

The optional storage test uses disposable PostgreSQL schemas and 32 workers. Each synthetic rider opens a session, saves a profile, records ride credit and reads their statistics. Every tenth rider stores a 64 KiB attachment. This measures database and file contention. The account count does not indicate simultaneous rider capacity.

The optional scale test creates its own loopback listener and temporary database. It assigns each synthetic rider a separate documentation-only IPv6 prefix through the trusted proxy path and sets its own socket capacity. It pre-mints synthetic guest tickets in memory so one local address can simulate thousands of riders. Authorization, movement updates and snapshots travel over actual WebSockets. It has no remote target option. Choose a smaller number if the host lacks file descriptors for both ends of each connection.

### Optional cross-machine test

Use the Mac client’s `CrossMachineTests` and a second machine on the same disposable HTTPS test service. Supply the same fresh, alphanumeric room code to both. From `Server/` on the second machine run `go run ../scripts/room-probe.go "$SERVER_URL" "$ROOM"`, then start the Swift test within 20 seconds. Both clients use demo guests. The probe checks nearby state, cheers, group pacing and sprint timing. For single-machine tests the probe also accepts a loopback HTTP address.
