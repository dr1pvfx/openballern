# Private rider library

The web companion and compatible Mac builds use the same signed-in account on the same server. Start the server with `-site` pointing at `Website/` to serve the landing page and the companion. For a local test from the repository root, use a temporary database.

```sh
state=$(mktemp -d)
scripts/heavy -- go -C Server build -o "$state/openballernd" .
"$state/openballernd" -site Website -db "$state/dev.sqlite"
```

Open [the local signup page](http://127.0.0.1:8787/signup). See [account setup](README.md#accounts-and-privacy) for mail configuration.

## Garage preview

In **Garage**, drag the bike or use the arrow keys to rotate it. **Home** resets the camera. **Show rider** adds your kit and **Spin** or **Pedal** plays a preview at the selected cadence. Use the focus menu for close-ups. The browser builds a simplified WebGL 2 model from the same frame measurements, stock builds, colours and wheel dimensions as the Mac. The **Paint photo** view shows the base club frame and its paint only. Browsers without WebGL 2 use that view automatically.

Camera angles, playback and undo history stay in the tab. **Save garage** sends the selected parts, rider appearance and jersey together. **Restore stock bike** keeps the selected frame, rider and jersey. **Revert** goes back to the last web save. The Mac checks your level when you equip the kit.

## Access and storage

All paths below start with `/v1/companion`. Native clients use the existing bearer token. Same-origin browser requests use the session cookie and `X-Companion: web` header, including file requests. Unsigned requests receive 401 and guests receive 403. Responses use `Cache-Control: no-store`.

The server uses account-scoped records in PostgreSQL or SQLite. Production keeps rider files separately under a private 16 GiB directory with [coordinated snapshots](../deploy/POSTGRES-RECOVERY.md). It stores measurements, designs, text and logo masks, workouts, training plans, route geometry and any ride records and files the rider saves. Updating a profile also changes the public display name. The username stays the same. Library data never contributes to leaderboard scores. The separate multiplayer design and live location switches still control those disclosures.

A FIT or CSV file may include heart rate and other sensor data. A mapped FIT may also include the rider's simulated location. Keep the database, WAL files and backups private. The server stores these files as received. Removing a record removes the server copy and its attachments from the library. Existing downloads, local game data and backups have separate lifetimes.

## Reading and writing

`GET /v1/companion` returns the library index, including `profile` and `garage` (initially null), arrays for `workouts`, `plans`, `routes` and `rides`, and a `versions` object. Attachments have their own download endpoints. Sort by `date` for ride history.

Send one JSON record per POST. Success returns HTTP 200 with the saved record or file summary. For an edit, append `?version=` with the revision from the index. The revision key is `profile`, `garage`, `workouts/<id>` or `plans/<id>`. Initial creation omits the revision. On a stale edit the server returns 409 and preserves the existing record. Fetch the index again before resolving a conflict. UUID comparisons are case-insensitive.

| Path | Content |
| --- | --- |
| `POST /profile` | `name` up to 30 characters, `weight` 25–250 kg, `height` 120–225 cm, `ftp` 40–600 W, `weeklyMinutes` 5–10,080, booleans `trafficEnabled` and `hornMuted`, and `preferredWorld` as a built-in world ID. Optional `showGhost` and `speedSettings` preserve existing values when omitted. |
| `POST /garage` | A complete string-to-string dictionary matching the Mac's `DesignCatalog.values`. Empty values clear overrides. The public `/assets/catalog.json` supplies valid options, colors, text limits, stock values and logos. The game checks level requirements before equipping a kit. |
| `POST /workouts` | UUID `id`, `name` up to 40 characters and 1–100 `blocks`. Each block has a unique UUID `id`, `name` up to 28 characters, `seconds` from 5 to 10,800, `absolute` and `percent`. Power targets are 20–250% of FTP or 30–800 watts when `absolute` is true. |
| `POST /plans` | UUID `id`, `name` up to 60 characters and 1–100 `sessions`. Each session references a saved `workoutID`, a `world` and a `startsAt` time in Unix seconds. A world is a built-in ID or `gpx-` followed by a saved route ID. |
| `POST /routes` | `name` up to 80 characters and `gpx` as UTF-8 XML. Returns `id`, `name`, approximate `distance` and `ascent` in metres. |
| `GET /routes/{id}` | The route summary plus `gpx` containing only the selected geometry. |
| `POST /rides` | UUID `id`, Unix second `date`, `title`, `duration` in seconds, `distance` and `ascent` in metres, `average` and `peak` watts, `kilojoules`, `input`, `mode`, `courseName`, `trafficReports`. Optional `fit` as base64 and `csv` as text. The response includes `hasFit` and `hasCsv` flags. |
| `GET /rides/{id}/fit` or `GET /rides/{id}/csv` | Download the original file, if present. |
| `DELETE /{collection}/{id}` | Remove a record from `workouts`, `plans`, `routes` or `rides`. Include the current version for workouts and plans. Update plans that still reference a workout or route first. |

Training plans stay private. To schedule a solo or group ride in the shared game calendar, use the [calendar endpoints](README.md#friends-and-scheduled-rides) with an empty `invitees` list for solo rides. GPX invitations carry the fingerprint and optional name. Each participant needs the corresponding track.

### My Workouts

**My Workouts** saves references to built-in workouts for the signed-in rider. These bookmarks have their own endpoint and stay separate from the editable intervals in `/workouts` and the sessions in `/plans`.

`GET /bookmarks` returns `{"accountID":"…","ids":[]}` for a new rider. The IDs are sorted, lowercase UUIDs. Use the signed-in rider's ID for `accountID` when sending changes. Browser clients can also send `X-Rider-ID` on reads and writes to detect a changed session.

`POST /bookmarks` accepts changes to the set and returns the same shape as GET. For example, to save one workout and remove another, send the following JSON with the current account ID and catalog UUIDs.

```json
{
  "accountID": "your-account-id",
  "add": ["11b0a7d2-8edd-492f-850b-a07db4677d10"],
  "remove": ["ba3b79bc-0ae4-4650-a3be-42cc06355dbb"]
}
```

Either array can be omitted. Include only changes made on this device. The server applies them together to the latest set without a client revision. Repeated additions or removals have no further effect. For conflicting edits to the same ID across devices, the last committed change wins. A malformed UUID or an ID in both arrays returns 400. An account mismatch in the body or exceeding 1,000 bookmarks or the library storage limit returns 409. All rejected changes leave the collection intact.

### Ride settings

The profile's optional `speedSettings` record contains `position` (Auto, Upright, Hoods, Drops or Aero), `surface` (paved, hardpack or loose) and `meter` (Trainer / hub or Pedals / crank). Include optional numeric overrides for loaded bike mass (`bikeKg`, 4–60 kg), drag area (`cda`, 0.12–1.20 m²) and rolling resistance (`crr`, 0.001–0.080). Omit a number inside the record to return that measurement to automatic. The lap ghost toggle only controls playback of a local best lap. Body composition, device settings, saved looks and sharing permissions stay local.

### Route handling and limits

GPX import selects the longest continuous track, falling back to route points. It discards timestamps, metadata, device data, extensions and unrelated sections. The route ID uses the same normalized source coordinates, optional elevations and directional SHA-256 prefix as the Mac. The website reports raw surface distance and positive elevation deltas. The Mac smooths the road and builds a 3D profile, so its final distance and climbing totals may vary.

- GPX imports accept up to 8 MiB, 250,000 points and 20 m–500 km. Ride attachments share an 8 MiB limit per ride. The server accepts two simultaneous uploads or downloads of these files and caps file request JSON at 12 MiB.
- Other companion POST bodies allow 64 KiB. Each account can store 100 workouts, 100 plans, 100 routes and 1,000 rides, with an overall 2 MiB limit on index records and 128 MiB on files.
- Duplicate route and ride IDs return 409. Remove the existing copy before replacing a file.

## Verification

Run the following checks from the repository root. The optional browser suite requires Node, Playwright and Google Chrome. It opens a fresh loopback listener and temporary database for each suite. Verification emails are simulated. The account and library tests perform real local writes without contacting a mail provider.

```sh
scripts/heavy -- go -C Server test ./...
deps=$(mktemp -d)
npm install --prefix "$deps" playwright
NODE_PATH="$deps/node_modules" scripts/heavy -- go -C Server test -tags browsertest -run '^TestCompanionBrowser$' -count=1 -v
```

The landing-page checks exercise mobile navigation, the Connections links, world previews, video playback and both galleries. The rider tests cover signup, recovery forms, profile estimates, ride settings, catalogue options, 3D rotation, custom bike builds, workouts, GPX import and ride exports.
