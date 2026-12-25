# Community maps

The version 1 API stores low-poly tiles as `game` and retains `realistic` for existing satellite tiles. Rides use the vector geometry and elevation grid from either format.

A rider can submit a single region for review. Each Web Mercator zoom 14 tile has one public version per style. Every new version enters a private queue, including the first proposal for a region. An operator compares it with the current version and decides whether to publish.

## Enable review

Set `OPENBALLERN_MAP_REVIEW_TOKEN` in the server process environment before startup. Use a separate, randomly generated secret such as 32 random bytes encoded as hexadecimal. Give the same value only to the reviewer through a private environment or secret manager. Keep it out of clients, command arguments, chat and logs. A missing or malformed credential disables new submissions and operator access. Existing approvals remain readable. Replace the secret on both sides and restart the server to rotate it.

The multiplayer service creates its SQLite tables and indexes on startup. Allow a 2 MiB request body through the reverse proxy. Keep paths, authorization headers and bodies out of logs. Both uploads and reads identify a region, so a sequence can reveal a route. The pending queue links an account ID to each submission for quota enforcement. The review response excludes that ID. Rejection removes the proposal. Approval drops the account link and replaces the previous public tile in one transaction. Protect database snapshots and backups, which may contain older rows.

## Compare tiles on your machine

Use Python 3.9 or newer. Run a trusted local model with a chat completions endpoint at `http://127.0.0.1:11434/v1/chat/completions`. Run the reviewer from the repository root with the secret in its environment.

```sh
python3 scripts/review-maps.py --model "$LOCAL_MODEL" --server "$MAP_SERVER"
```

Set `MAP_SERVER` to the trusted HTTPS origin of your multiplayer server. Omitting `--server` selects `http://127.0.0.1:8787`. Use `--port` to change the loopback model port. The script follows no redirects. The map credential goes only to the map server.

The reviewer pulls one candidate and its current counterpart at a time. If no approved version exists, it uses matching local scenery from `Resources/RSVE/Maps` when available. Realistic comparisons require the companion JPEG. This local reference appears as `current` with `bundled` set to true in saved comparisons. The server still sees baseline ID 0. Use `--no-bundle` to skip this fallback.

For each pair that passes the terrain check, it sends a terrain grid, elevation jumps, object counts, spatial coverage and photo statistics to the local model. Use `--full` to include all heights and vertices when the model has sufficient context. Add `--vision` for a vision model to see the actual orthophotos. Attribution is shown to you and excluded from the prompt. Verify sources, redistribution terms, geography and privacy before publishing. To inspect the exact data, use `--save` with an existing private directory. It creates a new file per pair and stops if the file already exists.

### Review checks

The reviewer checks all 4,225 elevation samples before consulting the model. A point at least 1,000 m above every immediate neighbour or below every neighbour blocks approval in this tool. The check includes diagonals and works at the edges of the tile. The reviewer prints the grid location and surrounding elevation range, then skips the model call. Check the original elevation source, missing-value handling and units before regenerating a damaged tile. A continuous high mountain can pass this check.

Other changes warrant a closer look. The reviewer warns about an elevation step of at least 300 m, a height above 9,000 m or a change of at least 500 m at the same grid point. It also flags a loss of 75% or more of road length, combined path and cycleway length or building footprint area against the approved or bundled baseline. These measurements allow roads to be split or joined. Losing all the baseline features also raises a warning. A genuine cliff or a corrected source may explain a warning, so check the evidence before deciding.

- Type `approve` to publish a candidate that passed without warnings. When warnings appear, publication requires `approve despite warnings`. A blocked candidate cannot be approved in this reviewer.
- Type `reject` to discard the proposal or `skip` to revisit it in a later pass. Press Enter to stop without changes.
- A changed baseline or an already decided proposal returns HTTP 409. Run the reviewer again to compare fresh data.

These checks run in the Python reviewer. The server validates the tile format and decision IDs independently. Other clients using the operator API must apply their own review checks.

## HTTP endpoints

| Request | Access | Result |
| --- | --- | --- |
| `POST /v1/maps` | Signed-in member | One version 1 tile as JSON. HTTP 202 for a queued submission or an identical pending or approved tile. |
| `GET /v1/maps/{style}/{x}/{y}` | Public | Approved tile JSON or HTTP 404. Use `game`, `realistic` or `auto`. Automatic selection prefers game, then realistic. |
| `GET /v1/map-reviews?after=0` | Operator bearer token | Oldest pending ID above the cursor with `id`, `candidate`, `currentID` and `current`. An empty baseline has ID 0 and a null tile. HTTP 204 ends the pass. |
| `POST /v1/map-reviews` | Operator bearer token | Send `id`, `currentID` and `decision` set to `approve` or `reject`. The two IDs must still match. |

The server caps a submission at 2 MiB and processes at most three uploads concurrently. Existing account rate limits apply. Keep uploads sequential and below four per second. The pending queue holds up to 128 submissions per account and 1,024 total. HTTP 429 can indicate a full queue. Public map reads allow a burst of 40 per source and refill at eight per second. They share the 24 concurrent download slots with release archives.

## Version 1 tile

- `version` is 1. `style` is `game` or `realistic`. `x` and `y` are integer slippy-map indices from 0 to 16383 at zoom 14. `credit` is a trimmed, single-line source and license credit of 1–240 UTF-8 bytes.
- `heights` contains 4,225 numbers in metres from −600 through 9,200. Use a 65 × 65 grid including the edges. Start at the northwest corner, proceed east, then south.
- `objects` is an array of up to 4,000 features with at most 32,000 points total. Each object has a `kind` and up to 256 `points` as `[u,v]` pairs in the unit square measured east and south from the northwest corner. Avoid consecutive duplicates.
- A `tree` has one point. A `road`, `cycleway`, `path` or `river` has at least two. A `building`, `water`, `forest`, `grass`, `farm` or `park` is a nondegenerate polygon of at least three points. Omit a repeated closing vertex. Buildings require a `height` in metres from 1 through 1,000 and may specify `color` as `#RRGGBB`.
- Only High tiles (`realistic`) include `photo`. It must be standard base64 of exactly 196,608 bytes, a 256 × 256 north-up RGB8 image in row order without headers or metadata.

Submit only data suitable for public redistribution. The service accepts no GPX attachments, external asset references or executable content. The server validates structure and limits. It cannot establish the truth of attribution or the accuracy of scenery.

## Prioritize scenery improvements

Enabling the operator review key also enables opt-in tile counts for signed-in, public Real Life rides. Apply the additive PostgreSQL migration before starting the new service. SQLite initializes the table on startup. See [the ride protocol](../Multiplayer.md#real-life-map-improvements) for the sampling rules.

The operator can request `GET /v1/map-demand` with the same bearer token as map review. The JSON array contains up to 1,024 tiles in descending order of outstanding visits, then x and y. Each entry has `x`, `y`, `visits` (all qualifying visits) and `pending` (visits since completion). Save the response privately for the [offline dashboard and builder](../scripts/world_tiles/README.md#rank-map-improvements). Treat snapshots as sensitive. Even aggregate counts may reveal rarely ridden locations.

After checking that an improvement is actually available, send `POST /v1/map-demand` with just `{"x":8192,"y":8192,"visits":12}` using the coordinates and visit count from the reviewed snapshot. This advances the completion count only through that snapshot. Newer requests remain pending. A repeated, unknown or future count returns 409. Marking work complete neither approves nor publishes a tile.

The database holds one row per visited tile with lifetime and completed counts. It stores no contributor identity, route, order or observation time. Batches flush independently of ride stats after 30 seconds, at 1,024 distinct tiles or on clean shutdown. These popularity estimates can miss visits during outages, queue saturation or a crash. A reconnect starts a new sample. Keep the operator token out of clients and logs.

## Coverage

Open `/atlas` to see playable scenery and public work in progress. Bundled, approved and streamable coverage take precedence over generating and queued work. Route catalogs provide outlines and details independently of availability. Each address is one XYZ tile at zoom 14. The page revalidates every minute while visible and on return. `GET /v1/coverage` sends sorted, distinct approved `[x,y]` pairs with an ETag. The service caches the query for one minute. Current clients retain the last successful view on transient errors.

The server package regenerates `assets/atlas.json` from the Mac bundle's RSVE maps and world outline. For a local site, run `python3 -B -m scripts.world_tiles.coverage "$SITE/assets/atlas.json"` in the repository root, pointing SITE at your disposable website directory.

### Publish a route collection

Use a dedicated **public** catalog and its completed hotspot export. Review every listed course for privacy and redistribution rights. The export contains course labels, distances, tile addresses, generalized public road linework, building and tree counts. Keep user activity, local worker directories, GPX files and source imagery private. Only approved community submissions appear automatically.

```sh
python3 -B -m scripts.world_tiles.coverage "$OUT/previews.json" \
    --public-catalog "$PUBLIC/courses.json" --collection "$PUBLIC/World rides"
OPENBALLERN_PUBLIC_ATLAS_INDEX="$OUT/previews.json" GOARCH=amd64 scripts/package-server.sh
```

Use the hotspot Python environment for the first command. Missing, damaged or mismatched tiles abort the export before replacement. Inspect the result before including it in a public package. To refresh after a new public build without restarting the website, atomically replace `assets/previews.json` in the live site with the reviewed file (mode 0644). Keep production changes within the approved deployment scope. The installer preserves this index on upgrades without a new one. An explicitly empty catalog withdraws the route collection. Generated indexes stay out of version control.

## Operator Atlas archive

An operator may opt a dedicated mapper into automatic delivery. This is separate from community review. Each successful upload makes the **exact zoom 14 tile address public** on the coverage map. A series of addresses can reveal sensitive locations. Only configure this for approved coverage and sources. By default the archive keeps native scenery private. Streaming requires a separate operator opt-in.

Set `OPENBALLERN_ATLAS_DIRECTORY` to an existing absolute, private, writable directory outside the site and rider file store. Use a separate systemd StateDirectory on Linux. Set `OPENBALLERN_ATLAS_WRITER_SHA256` to the hexadecimal SHA-256 of the UTF-8 bytes of a dedicated 64-character lowercase hex token generated from 32 random bytes. The operator keeps that token on the mapper. Use a private environment file for the server configuration. Missing configuration disables the archive and queue endpoints. Never use an account or review credential for this purpose.

* `POST /v1/atlas-sync` accepts one native cell of at most 2 MiB over HTTPS with the dedicated bearer token and a lowercase `X-Atlas-SHA256` digest. The trusted mapper validates geometry and packs credits. The archive checks the digest and compressed envelope, reads the address from the payload and writes an immutable file. A matching retry returns 200, a new cell returns 201 and a different payload at an occupied address returns 409. This is a trusted writer interface. The game validates geometry again before rendering.
* `GET /v1/atlas-coverage` returns the sorted address pairs and an ETag. It includes no file paths, imagery, rider data or job timestamps. The site refreshes once per minute.
* The solo writer reports the two active spiral lanes and up to four upcoming addresses to authenticated `POST /v1/atlas-status`. Local reservations are omitted. Dispatched jobs travel separately as `requested` and the server retains only addresses in the public featured catalog. Never put rider jobs in `active` or `queued`. Activity expires after 20 seconds without a report.
* Public `GET /v1/atlas-status` returns deduplicated active and queued cells (including unfinished public classics) and up to 32 recent completed addresses. The page polls every three seconds while visible. This endpoint never queries rider libraries. Completion immediately supersedes pending work.
* At 8 GiB of payloads or 180,000 cells the server returns 507 for new cells. Monitor storage, retry counts and free space. Plan an archive move or retention policy before reaching the cap. No existing files are evicted. Restart after any offline maintenance to rebuild the index. This archive is independent of PostgreSQL backups. Keep the mapper database backed up. To restore an empty server from the worker, stop the worker and insert missing addresses with `INSERT OR IGNORE INTO outbox(x,y,fresh) SELECT x,y,0 FROM results` in a transaction, then restart.

### GPX queue and featured routes

With an operator archive enabled, Companion advertises `atlasEnabled`. A signed-in rider can include `"map": true` in a route upload or POST an empty object to `/v1/companion/routes/{id}/map` for their own saved route. Omitted or false keeps imports private. The website preselects mapping and explains the public footprint before submission. The owner sees a dot-separated list of zoom 14 tile keys (x × 16384 + y) in the route's `atlas` field. Intersect with live coverage for progress. Deleting a route withdraws its outstanding request on the next successful poll. Completed, cached or in-flight work and independently requested cells may still appear publicly.

The dedicated writer can GET `/v1/atlas-jobs` with its bearer token. This returns up to 512 missing coordinate pairs in library insertion order, followed by operator routes. Only the longest continuous imported segment contributes, sampled at most 40 m apart with a 525 m scenery buffer. Duplicate cells share one job. Each successful archive upload removes the cell from subsequent responses. No rider IDs, names, original tracks or account credentials are needed on the mapper. Treat this feed as sensitive location data.

For the 28 Atlas classics, use the public Atlas **Rides** export and a new staging directory outside the checkout. The staging script reads only the listed GPX files and checks each against its reviewed SHA-256. It uses the original bundled Deichrundfahrt with millimetre elevations to preserve the RSVE multiplayer and saved ride ID. Keep the existing eight slugs stable. Never add rider libraries, timestamps or telemetry to this collection.

```sh
python3 scripts/atlas-classics.py "$PUBLIC/Rides" "$STAGE"
(cd Server && OPENBALLERN_TEST_CLASSICS_DIRECTORY="$STAGE" ../scripts/heavy -- go test -count=1 -run TestStagedClassics -v)
```

With a disposable loopback server configured to use that directory, check the listing, download all 28 courses and verify the native route picker with `OPENBALLERN_TEST_CLASSICS_SERVER="$LOCAL_URL" scripts/heavy -- swift test --filter RouteLibraryTests`. The app shows the bundled Außenalster alongside the collection. Deichrundfahrt appears once under Atlas classics when featured and returns to RSVE offline. The website merges matching previews with their downloadable classics.

Only during an approved deployment, back up the existing catalog, install the staged `classics.json` privately in the archive root with service read access and restart. The operator catalog is a JSON array with `id` (lowercase slug), `name`, `country`, `source` and `gpx` (XML string) per entry. Use `osrm` for FOSSGIS routing (also the default for older catalogs), `osm` for the mapped Al Qudra loop and `rsve` for the club plan. The server recreates credits from the source and strips original metadata. A missing or invalid catalog leaves rider mapping operational.

GET `/v1/atlas-classics` lists public footprints and directional GPX fingerprints (`trackID`). GET `/v1/atlas-classics/{id}` downloads cleaned GPX. Both endpoints use only the operator catalog. Live coverage is independent of scenery approved for game distribution.

### Streaming to the game

Only enable `OPENBALLERN_ATLAS_STREAM=1` after reviewing the archive and ongoing sources for public redistribution, including survey imagery and credits. This requires the existing writer configuration. The public coverage response advertises streaming with `X-Atlas-Streaming: 1`. No writer credential is distributed. Unset the switch and restart to withdraw downloads.

* Anonymous `GET /v1/atlas-tiles/{x}/{y}` reads a single indexed, complete zoom 14 tile under the map rate and download limits. It returns 404 for absent coordinates and 200 with the original raw DEFLATE payload and `X-Atlas-SHA256` for available scenery. Successful writer commits become readable immediately. The service never enumerates directories or serves private library files through this endpoint.
* On Mac, open Real world → Routes to browse Atlas classics, RSVE routes and local GPX files together. Selecting a classic downloads its GPX geometry anonymously and saves it locally. The app matches local routes by fingerprint to avoid listing duplicates. Enable Stream missing areas to load scenery on demand. The 3D preview and ride use the same stream. Personal tiles and local Atlas files win, followed by the live Atlas, reviewed maps and the existing fallback providers. High falls back to normal geometry if the tile lacks a ground image. Free roam retains live streets, building footprints and collision data, adding Atlas terrain, measured vegetation and street furniture.
* The app requests only nearby addresses, anonymously, from the selected game server. No track name, rider token or GPX is sent. Up to four cells load concurrently and eight decoded cells remain in memory per loader. Missing cells are checked again after 30 seconds. The client verifies the checksum, decompression budgets, tile ID and scene contents before use. Streamed data never enters the editable map library. Offline and local Realistic rides make no streaming requests.
