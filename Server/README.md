# openballern multiplayer server

One Go process serves the [native client protocol](../Multiplayer.md) over HTTP and WebSockets. A server instance owns its accounts, leaderboards and live rooms. Riders see the same results when they use the same server.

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

The optional `-site` points to a real directory containing only public files. Copy the contents of `Website/` there. The server exposes the index, `style.css`, `ride.js`, favicons and supported media, font, script and style files under `/assets/`. The `/signup`, `/login`, `/verify`, `/reset` and `/companion` pages share `companion.html`. The built-in garage catalog is available at `/assets/catalog.json`. It rejects directory listings, dotfiles and symbolic links. Serve scripts and styles from the same origin. The embedded `/status` page and `/health` work without a website.

For local downloads place `openballern-macOS-arm64.zip` at the site root. Publish a finished archive by atomic rename to that exact filename. `GET` and `HEAD` on `/download` support HTTP byte ranges. With no local archive they redirect to the matching asset on GitHub release `v0.1.4-alpha.5`. Update the fallback tag in `site.go` before shipping a new release. The service opens its site root once, so restart after replacing the directory itself.

### Optional LiveKit voice and video

Run LiveKit alongside the game server using the [deployment instructions](../deploy/README.md). Set `LIVEKIT_URL` to the public WSS origin, such as `wss://voice.example.org`, and set the matching `LIVEKIT_API_KEY` and `LIVEKIT_API_SECRET` on the Go service. Use a dedicated secret of at least 32 bytes. Keep the secret outside the site and client. For local development only, loopback accepts `ws://127.0.0.1:7880` and a development key pair. Unset all three to disable the feature. Partial or invalid settings disable voice and produce a startup warning. The ride service continues to run.

The [ride protocol](../Multiplayer.md#proximity-voice-and-video) issues [LiveKit join tickets](https://docs.livekit.io/frontends/reference/tokens-grants/) over an authorized ride socket, including guest sockets. A random media room belongs to one active world and room code and is discarded when the last ride socket leaves. The Go service sends consenting clients the current media identities of riders within 50 metres. The clients use this list for publication permissions and selective subscriptions. LiveKit handles the media traffic. The ride database stores no tickets, media or voice settings.

Proximity follows rider-reported distance. A modified client can misreport its position and nearby riders can record what they receive. Other LiveKit participants in the same room can see opaque participant and track metadata. Use scheduled rooms to limit ride membership. Monitor media capacity independently of the game's socket limits.

#### Local media test

Use an isolated game server with a disposable database and a loopback LiveKit instance. Both must be listening locally. The optional Python probe acts as a second rider for two minutes, publishing silent audio and 640 × 360 video without using a microphone or camera. Its dependencies are only for testing.

On a Mac with a display and Python 3.11 or newer, run these commands from the repository root. Adjust the game port to match the test server.

```sh
swift build --build-tests
python3 -m venv .build/voice-probe
.build/voice-probe/bin/python -m pip install aiohttp==3.14.5 livekit==1.3.0
export OPENZWIFT_TEST_SERVER=http://127.0.0.1:18787
export OPENZWIFT_WINDOW_TEST=1 OPENZWIFT_TEST_VOICE_ROOM="VTEST$RANDOM"
.build/voice-probe/bin/python scripts/voice-probe.py &
probe=$!
# Once the probe prints Ready, run the seven tests.
swift test --skip-build --filter VoiceChatTests
kill "$probe"
```

Check for zero skips. Tests cover push-to-talk, profile changes, video decoding, distance cutoffs, lap wrap, disconnecting media while riding and the on-screen position of the tile.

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

## Accounts and privacy

- New accounts use an email address and a password of at least 12 characters and at most 128 UTF-8 bytes. Choose a case-insensitive username of 3–24 ASCII letters, numbers or underscores. Usernames can be discovered through registration and friend requests. A blank display name generates a random nickname. Display names accept up to 30 printable Unicode characters after trimming, excluding the @ sign. Email addresses are lowercased and private.
- A registration becomes active after confirming the chosen password with the email link or code. Verification links last 24 hours. Resending keeps earlier unexpired links valid until one succeeds. Password-reset links last one hour and only the newest works. The newest six-digit code also works for 15 minutes, with a five-attempt limit. Request a fresh code after a server restart. Resetting the password revokes existing sessions and ride sockets.
- Upgrades add `account_emails` and `auth_challenges` alongside existing accounts. Riders with an old username-only account can use `/login#legacy` with their existing password and add their email in the same browser. Linking requires the current password and replaces all earlier sessions. Once linked, sign in with email. IDs, prior credits, friendships and scheduled rides are preserved.
- Passwords use [Argon2id](https://pkg.go.dev/golang.org/x/crypto/argon2) with an independent 16-byte salt, 32 MiB of memory, three passes, one lane and a 32-byte result. Four simultaneous hash workers bound active hashing. See the [OWASP password storage guidance](https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html).
- Native sign-in returns a 32-byte random bearer credential encoded as unpadded URL-safe base64. The browser uses a same-origin HttpOnly, SameSite=Lax cookie with a Secure flag outside direct loopback development. The [authentication protocol](../Multiplayer.md) covers both. Only its SHA-256 digest goes into SQLite. Sessions expire in 30 days, up to eight per account. Logout and session eviction also disconnect a socket using that credential.
- Guest identities and session digests live only in memory. Guest access expires after 12 hours or a server restart. Guest and demo results have no persistent credit. IP and account rate counters are temporary in memory.
- A rider shares their opaque ID, nickname, distance, speed, power, cadence, bike, jersey color, demo flag and sprint status with nearby riders. With **Share design online** enabled, nearby riders also see the equipped kit, including its text and badge masks. The service relays design changes in memory and keeps account totals and per-world sprint bests. The separate [companion API](companion.md) stores private profile and garage settings, workouts, plans, GPX routes and ride archives when riders save or sync them. Archives can contain precise coordinates and heart rate. Protect the database and backups accordingly. Registered results in private rooms still contribute to global standings. Everyone signed in, including guests, can read the displayed names and values on the top-25 leaderboards. Use a display name suitable for public view.
- Online GPX rides use a route fingerprint and distance. Riders with the same GPX can infer your virtual position. The optional [friends map](../Multiplayer.md#gpx-routes-and-the-optional-friends-map) lets riders in a nonempty room share virtual coordinates across routes. It requires both participants to opt in on this ride. Anyone who knows or guesses an ordinary room code can enter and opt in, including a guest. Use a random 16-character room code shared privately or choose an invitation-only scheduled ride. The server discards a map position on withdrawal, pause, disconnect or three seconds of inactivity. It hides paused and stale GPX riders from nearby views. Keep socket content and query strings out of proxy logs.

## Friends and scheduled rides

These endpoints require a signed-in account using a native bearer token or a web session. A guest receives HTTP 403. Usernames are case-insensitive. Successful changes to friends or the calendar return `{"ok":true}`.

| Request | Behaviour |
| --- | --- |
| `GET /v1/social` | Returns the account username, friends and the calendar. Friends have status `incoming`, `outgoing` or `friend`. Each calendar entry lists the host, invited usernames, display names and their replies. Only the host and invitees see this list. |
| `POST /v1/friends` | Send a username and one action from `request`, `accept`, `decline` or `remove`. Only the recipient can accept or decline. Remove withdraws an outgoing request or ends a friendship. |
| `POST /v1/schedule` | Use `create` with title, world, startsAt (Unix seconds), band, invitees and an optional GPX routeName. For `rsvp` send id and rsvp set to `going` or `declined`. Only the host can send `cancel` with the id. |
| `POST /v1/join` | Send either a friend username or a scheduled ride id. The response includes world, routeName, room, band, distance in metres and the active rider's demo flag. Query again at ride start for a fresh offset. |

Set `friends=1` on the ride WebSocket to let confirmed friends join that ride by username. The default is off. A visible rider shares the route ID, distance, demo status and group pacing in the friends list. Joining discloses the room code. Scheduled sessions are visible only to friends with access to that event. A free-roam join needs a coded room, current map sharing and explicit friend access. Only the authorized join response contains the starting coordinates and bearing. See the [wire protocol](../Multiplayer.md#friends-and-scheduled-rides). Paused riders and riders without a fresh tick for three seconds are hidden. Removing a friend prevents further lookups. A previously shared ordinary room code still works, so change it for future rides if needed.

On an ordinary ride a signed-in rider can change visibility at any time by including the boolean `friends` in a tick. Omitting it keeps the current setting. Send the latest choice on reconnect. Guest and scheduled ride sockets ignore this field.

Scheduled rides open 15 minutes before the start and close 12 hours after it. Joining by ID automatically sets the attendee's RSVP to going. A participant can join without the host. A late arrival starts at the active host's current distance, the earliest active participant's distance if the host is away, or zero when the room is empty. The first tick is a baseline. Only subsequent valid movement earns credit.

Scheduled room codes match `^OZE[A-Z2-7]{13}$`. Every socket connection needs the correct world and an authorized host or attendee marked going. Joining by friend username also requires an invitation when the friend is in a scheduled room. Declining disconnects that attendee. Removing a friend revokes invitations directly between that pair, including access to their active scheduled rides. Cancelling disconnects everyone.

Scheduled GPX rides store the route fingerprint (`gpx-` followed by 32 lowercase hexadecimal digits) and optional display name. Each participant needs the matching track locally. The server receives no GPX file or coordinates when scheduling. The optional live map requires separate per-ride consent. On first startup the server adds three tables and indexes for friendships, schedules and invitations to the existing SQLite database. Cancellation deletes the schedule and invitations, and a minute-by-minute cleanup removes expired entries.

## Live riding and scoring

The socket accepts one connection per identity. A newer connection replaces the previous one. Send the first tick promptly to start snapshots. The server sends four updates per second with at most 12 other riders within 400 metres around the lap, including across its seam. Room count includes the recipient and paused riders. Demo riders share presence with other riders. The sprint leader and group pace are computed separately for each category.

GPX routes use a linear distance with no sprint or lap seam. Only riders on the same route in the same room affect nearby riders, cheers and group speed. Up to 64 consenting riders sharing the room appear as separate map markers. GPX rides only contribute to aggregate activity totals.

The optional tick field `soloSpeed` is the unaided speed in metres per second. Values outside (0, 45] fall back to actual speed for group pacing. Opted-in moving riders contribute to a mean unaided speed and circular group centre. The correction is capped at ±2.5 m/s. A solitary rider, an ambiguous centre or entry into the 200–450 metre neutral zone disables assistance.

The server interpolates the 250 and 450 metre crossings on its own clock. A pause, gap over three seconds, implausible movement, assisted speed reported inside the segment, no power throughout the segment or inconsistent integrated speed invalidates the attempt. The fastest active result in the room earns green. A registered rider earns a win by beating another active registered rider's valid time and taking the lead, at most once per ride. Solo times can establish a personal best. Measurements still depend on honest clients and do not authenticate a physical trainer.

`GET /v1/me?world=azure` includes `distanceRank` and `sprintRank`. Zero means unranked. Ties share rank. `GET /v1/leaders?world=azure` returns the top 25 by total distance and by sprint time in the selected world. Both endpoints default to Azure.

## Storage and service limits

A single [SQLite](https://pkg.go.dev/modernc.org/sqlite) WAL connection serializes transactions. The room loop queues aggregate changes for a separate writer. A socket's first cumulative sample establishes the baseline. Only subsequent plausible active deltas earn credit. A reconnect to the same room within two minutes with nondecreasing distance preserves ride and win counts. Distance covered while disconnected is omitted.

The server checkpoints every 30 seconds, on sprint improvements, at disconnect and on finish. Explicit finish waits for the queued commit. SIGTERM or Ctrl-C drains pending activity. An abrupt shutdown can lose work since the last checkpoint. SQLite uses NORMAL synchronous mode. If a batch still fails after retries, the process reports HTTP 503 at `/health` until restart. Check disk health and free space. Failed batches may be lost.

For a consistent backup, stop the service cleanly before copying the database and any remaining WAL sidecar together, or use SQLite's online backup facility. Restrict access to all copies. A restored database also restores the saved session digests and expiry dates.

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

```sh
go test ./...
go test -race ./...
go vet ./...
OZ_LOAD_RIDERS=3000 go test -run '^TestLoopbackScale$' -count=1 -v -timeout=90s
OZ_LOAD_DESIGNS=1 OZ_LOAD_RIDERS=3000 go test -run '^TestLoopbackScale$' -count=1 -v -timeout=90s
```

The optional scale test creates its own loopback listener and temporary database. It assigns each synthetic rider a separate documentation-only IPv6 prefix through the trusted proxy path and sets its own socket capacity. It pre-mints synthetic guest tickets in memory so one local address can simulate thousands of riders. Authorization, movement updates and snapshots travel over actual WebSockets. It has no remote target option. Choose a smaller number if the host lacks file descriptors for both ends of each connection.

### Optional cross-machine test

Use the Mac client’s `CrossMachineTests` and a second machine on the same disposable HTTPS test service. Supply the same fresh, alphanumeric room code to both. From `Server/` on the second machine run `go run ../scripts/room-probe.go "$SERVER_URL" "$ROOM"`, then start the Swift test within 20 seconds. Both clients use demo guests. The probe checks nearby state, cheers, group pacing and sprint timing. For single-machine tests the probe also accepts a loopback HTTP address.
