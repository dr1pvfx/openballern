# Atlas · continuous world mapping

**Design proposal.** Ship rideable routes first. Keep a versioned worldwide fallback, build detailed tiles around roads and invest survey and vision time where riders benefit. Measure the percentage of each ride with continuous, current scenery. A count of generated files alone cannot distinguish a seamless ride from disconnected pieces.

The offline calculator at the end of this document is implemented. The proposed coordinator, update service, work pool and game delivery path below still need implementation and separate rollout approval.

## What counts as complete

| Layer | Contents and build rule | Completion measure |
| --- | --- | --- |
| World fallback | Pinned vector and elevation archives and reusable low-poly land, water and vegetation materials. Generate nearby geometry on demand. Share empty ocean resources across cells. | Every supported position renders or has an explicit, visible data gap. Measure cold-start and offline behavior separately. |
| Rideable network | Inventory cycling roads, paths, bridges, tunnels, intersections and route approaches. Prepare terrain, road surfaces, water, mapped footprints and height-based vegetation through deterministic builders. | Share of known rideable kilometres passing a continuity test, by region. Report unknown access separately. |
| Detailed corridors | Build the camera-visible neighborhood around popular or broken routes. Add measured crowns, survey roof and wall meshes, lamps, texture and local material estimates. | Demand-weighted coverage, longest missing segment, transition defects and frame time. |
| Maintained world | Record input editions, coverage gaps and source freshness per layer. Update changed components without discarding a better survey. | Time from an upstream change to a validated candidate and the fraction of changes older than target. |

The current z14 grid has 268,435,456 addresses between about ±85.05° latitude. It excludes the polar caps. Ocean, inaccessible terrain and cities need different budgets. Maintain a sparse inventory of actual work. A tile with no roads can still supply mountains, trees or a coastline visible from a ride.

### Build the denominator first

1. Mirror one verified vector edition and an elevation release. [Protomaps downloads](https://docs.protomaps.com/basemaps/downloads) describes daily archives, hashes and regional extraction. Use bulk inputs and bounded caches. Follow the [OSM tile use policy](https://operations.osmfoundation.org/policies/tiles/) and keep interactive tile services out of batch jobs.
2. Stream a routable OSM extract with access tags and topology into a regional index. Resolve country defaults, explicit bicycle restrictions, crossings, grade separation and ferries. Keep ambiguous access separate. Simplified visual lines cannot determine safe routing. Use stable edge IDs and split length at tile boundaries.
3. For each eligible edge, mark the exact z14 cells it crosses and a second set for the camera footprint. Start with a 525 m margin in ground metres, varying projected radius with latitude. Wrap longitude, clip at Mercator limits, deduplicate overlaps and retain neighboring height samples. Use coastlines to accelerate empty-space checks. Always retain bridge, island and crossing exceptions.
4. Store occupancy as bitmaps within z8 blocks of 64 × 64 cells. One global bit plane is 32 MiB before compression. Store road length, feature counts, input hashes and costs only where useful. Report measured road-only, camera-inclusive and empty counts. Recompute the denominator when topology changes.

Keep source edition, attribution and permitted uses with every asset. Review [OpenStreetMap attribution and license requirements](https://www.openstreetmap.org/copyright) and each imagery or survey source before moving data between pools or distributing it. A private game pack and a public base tile have different contents.

## Architecture and authority

```text
source mirrors → inventory and change index → desired tile revisions
                                            ↓
demand totals + defects + coverage goals → scheduler and lease ledger
                                            ↓
       geometry / elevation / vegetation / Qwen / survey workers
                                            ↓
  immutable candidate blobs → independent tests → revision manifest
                                            ↓
                    reviewed rollout → game caches
```

Start with a single writer and local SQLite WAL for a pilot. Keep the database on the coordinator's disk. Workers pull tasks. Move the ledger to PostgreSQL when measured contention, multiple schedulers or resilience requirements justify it. Put source blocks, results and manifests in immutable content-addressed storage outside the database. A scheduler restart must leave all accepted work recoverable.

| Worker | Input and output | Where to run |
| --- | --- | --- |
| Inventory | Source editions, old/new bounds, edge index → affected tiles and dependency hashes | Trusted CPU host close to source cache |
| Geometry | Features and shared border samples → roads, terrain, water and building shells | CPU batch pool, spatially adjacent tiles |
| Vegetation | Canopy windows and exclusion geometry → deterministic crown positions, height and width | CPU workers with RAM and raster cache |
| Vision | Approved resized crop and constrained vocabulary → four quadrant material labels or abstention | Local Qwen or authorized remote inference slots |
| Survey | Licensed measured geometry → roof faces, walls, holes, footprints and credits | Pool permitted for that dataset |
| Assembly | Validated components → ATG2 game tile and, if eligible, separate public base JSON | Trusted coordinator or builder |
| QA | Baseline, candidate, neighbor edges and test route → checks and defect records | Independent CPU tests, sampled GPU renders and human review |

**Spend Qwen time selectively.** Run it only when usable imagery and buildings overlap, no better measured appearance exists, and the crop or model recipe has changed. Cache by crop hash, preprocessing, weights, quantization, projector, prompt, schema and decoding settings. A repeated crop should reuse its decision. Route low agreement to a second independent review for high-impact locations only. Retain the prior appearance or use a neutral material on uncertainty. Model output never supplies lane connectivity, collisions, geometry, executable commands or release decisions. Evaluate any smaller model against a fixed, human-labeled holdout before changing recipes.

### Borrowed capacity

A slot means one simultaneous inference at a measured throughput. Several agents sharing the same GPU may provide only one slot. Start with one slot on one approved machine. A site-local adapter can call an already-running inference endpoint. Advertise supported recipes, available memory, acceptable data class, time window, wall-power limit and a maximum number of in-flight jobs. Default to zero capacity until explicitly enabled by that site's owner.

Only allow reusable public inputs whose terms permit that processing. Keep personal ride counts, GPX, private tile plans, home origins, account IDs, raw survey files and operator credentials on trusted systems. A crop can reveal a place. Send only public batch crops from regional sweeps using opaque job identifiers. Never send a rider's ordered or demand-ranked sequence. A private prioritization decision can consume an already cached public result locally.

Use an outbound authenticated connection, a revocable per-worker identity and short-lived read/write grants restricted to one input and candidate. Deny cross-pool access and public listing. Keep the coordinator's review key separate. Enforce size limits, sandbox decoders, reject unrequested blobs, expire temporary files and return capacity immediately to the site's primary work. Pause stops claims, cancels or drains in-flight work, releases GPU memory and survives restart.

## Revision and lease contract

Store four small record types. All hashes are over canonical inputs including clipping, padding, projection, code version and random seed where applicable.

| Record | Key and essential fields |
| --- | --- |
| Desired | `(z,x,y,layer)` → generation, selected input digest, recipe, pool, dirty reason, priority, active artifact |
| Job | Unique `(z,x,y,layer,input_digest,recipe)` → desired generation, state, attempt, lease token, expiry, retry time |
| Artifact | Content hash → format, bytes, source IDs, credits, QA results, dependencies, seam hashes, quality tier |
| Manifest | Revision → parent, immutable block index, compatible reader versions, changes, tombstones, review decision |

The generation check also applies when an old job key is requested again. Reuse an existing validated artifact for the same key. If reissuing a cancelled key, advance the fencing token and generation. An old result cannot overwrite a newer revision.

1. **Claim.** In one short transaction select an eligible ready job, check pool and capability, set leased state, increment the attempt and issue a random token with a coordinator-clock expiry. A task may read neighboring data but writes only its owned output. Claim small spatial batches with independent tokens.
2. **Heartbeat.** Start with six-minute leases and renew every minute while progress is advancing. Bound renewals by measured stage runtimes. Paused agents surrender claims. An isolated agent may finish a cached candidate but cannot promote it. Stop taking new work while disconnected.
3. **Finish.** Upload a temporary blob first. Recompute its hash and verify schema, identity, size and provenance. Accept by comparing current lease, expiry, desired digest and generation in one transaction. Repeating an accepted finish with the same hash returns the prior receipt. Reject stale tokens and quarantine divergent outputs. Use a short-lived receipt so a lost response does not trigger a rebuild.
4. **Recover.** Expired claims re-enter the queue with backoff and jitter. After three failures quarantine the stage, retain the previous good tile and keep other regions moving. Reopen only on a corrected input or deliberate retry. Disable a broken source across workers during outages. Clean orphan uploads after the maximum lease and retry window.

This provides one accepted result per revision. Crashes can still cause repeat computation. Measure both duplicate attempts and duplicate acceptances.

## Update loop

* **Demand.** Poll the operator [pending counts](../../Server/Maps.md#prioritize-scenery-improvements) on a trusted host. Upsert cumulative counters by tile. Never add two polls of the same snapshot. Keep local history separate. Demand increases priority only if a real gap, new input or measurable quality opportunity exists. Link the observed count to the enhancement request. Acknowledge only through that count after the improved version is available to those riders. A local preview or completed build does not qualify.
* **Map changes.** Pilot daily regional snapshot comparisons. At scale, maintain a sequenced OSM replica with an index of node → way → relation dependencies. [Osmium apply-changes](https://docs.osmcode.org/osmium/latest/osmium-apply-changes.html) describes ordered application of extract updates. Persist source cursor and dirty records together. On a gap, stop that source and repair from a verified checkpoint. Invalidate both previous and new extents, including deletions, parents and all affected borders.
* **Raster and survey changes.** Compare per-window hashes for elevation, imagery and canopy releases. New elevation affects terrain normals and ground-contact geometry. A moved building affects nearby vegetation clearance. New aerial color alone may only require material labels. Track the capture date separately from download time. A new archive date alone should not rebuild a continent.
* **Recipe changes.** Shadow a stratified sample first. A model change invalidates vision decisions that reference it, not every road. Defer low-value churn. Coalesce repeated edits for 24 hours except urgent regressions. Periodically audit random cells against a full rebuild to catch missed dependencies.

### Allocate work fairly

Start with a rolling allocation of **worker seconds within each compatible pool**. Give 40% to missing or broken ridden corridors, 25% to source changes and stale high-use tiles, 25% to uninterrupted expansion and 10% to QA and experiments. Lend idle capacity, protect expansion and preempt on severe ride-breaking regressions. Measure actual service time and update each pool's cost estimate. Keep at least one path for cold regions to progress.

Within a lane, use `(1 + log2(1 + pending)) × expected_quality_gain × continuity_bonus / expected_seconds`. Start with a 3× bonus for closing the last gap in a route. Promote oldest eligible jobs weekly so expensive cities do not starve. Pin a minimum acceptable quality per layer. Revisit high-demand locations when better data appears. Repeating the same recipe on unchanged data earns no gain.

Complete connected road segments and camera borders before enlarging the radius. Preserve the home-outward spiral as a tiebreaker inside the home region. At world scale cycle through regions, then fill adjacent blocks to reuse caches. Avoid a giant sorted table of every possible address.

## Scenery quality and delivery

* Require bounded decoding, matching address and source credits, valid rings and holes, height ranges and stable feature ownership. Compare shared terrain edge samples, road endpoint IDs, clipping and colors with adjoining tiles. Check both sides when a boundary changes. A crossing building has one stable owner and neighboring readers load a halo.
* Compare feature counts, road length, crown density, heights and bytes against the previous version and region baseline. A sudden loss of buildings or a missing road triggers review. Check low-poly silhouettes, grade separation, tree exclusion zones and frame time in road and aerial renders. For encoding-only changes require equivalent decoded data and matching reference renders.
* Stage a seam-connected change set against a pinned parent. Recheck that parent before promotion. Reject stale results, preserve all better survey layers and publish an atomic manifest only after authorization. Separate immutable regional packs from small changed-cell overlays. Compact overlays during low demand. Keep two known-good manifests and all referenced blobs through rollback. Garbage-collect only unreferenced objects after a grace period.
* Clients fetch just the route and nearby blocks, verify hashes and credits, write atomically, pin a revision for the ride and retain local custom overrides. Keep the last good tile or a fallback offline. Current private Atlas files enrich GPX scenes. Free roam still requires its live streets and collision data. Support for signed region manifests, incremental sync and merging visual layers into free roam needs new client work.
* Keep map approval and distribution separate. The current public API accepts reviewed base tiles only. Never distribute private ATG2 packs, individual location histories or restricted source layers through that API.

## Migration without double assignment

Today [pair.py](pair.py) permanently reserves routes and distributes other spiral indices 2:1. One machine going offline leaves its share outstanding. [queue.py](queue.py) already offers expiring leases for a separate, fixed-snapshot coordinator. Starting that queue on the same cells does not inform the pair. Do not mix the schedulers in one ownership domain.

| Phase | Deliverable | Exit condition |
| --- | --- | --- |
| 0 · Measure | Leave both workers running. Collect a week of active hours, saves, retries, input bytes, output sizes, wall power and queue wait by workload type. Reconcile results using closed SQLite backups. | Count distinct completed addresses, missing corridors, known versions and remaining reservations. Check free disk on both machines. |
| 1 · Shadow | Build a read-only inventory of results. Choose a representative 1,000-cell benchmark including dense city, rural roads, coast, forests, bridges, borders and missing sources. Replay privately from frozen inputs without changing installed scenery. | Compare geometry-only, selective vision and current full jobs. Measure p50/p95 time, quality gains, acceptance rate and bytes per stage. |
| 2 · Pool at home | Add desired revisions, heartbeats, immutable results, a membership epoch and pause-aware pull workers. Rehearse cutover on disposable data. | Two workers survive forced disconnect, restart, duplicate submission, late finish and rollback. No missed cells in an audited region or duplicate acceptances. |
| 3 · One borrowed slot | After permission, give one inference-only worker a limited public batch. Pilot 100 labeled crops and then 1,000 public jobs. | No private input or excess permissions. Stop or drain on demand, validate model output locally and demonstrate a measured gain per GPU-hour. |
| 4 · Expand | Add capacity one site at a time. Start with connected regional corridors before country sweeps. | Accepted output rises without degrading ride quality, source services, the work site's primary tasks or storage headroom. |
| 5 · Maintain | Enable sequenced change processing, independent QA and reviewed delivery in stages. | Measure age of dirty work, regressions, demand-weighted coverage and recovery drills continuously. |

**Cutover transaction.** Pause both old supervisors and disable their automatic solo restarts during the approved migration window. Wait for acknowledgments from both. If either is unreachable, keep it owner of its entire old partition and defer global handoff. An unmodified offline worker cannot observe a new coordinator epoch. Take final consistent backups, verify plan fingerprints and each cursor, import results by address and hash and transfer unfinished priority jobs. Mark missing provenance as unknown. Do not invent a current source edition for old data.

Compare the imported union with both snapshots and reconcile discrepancies. Require a zero-overlap dry run before activating the next epoch. Both upgraded agents must refuse to start solo and reject work outside the active epoch. Start one, verify its receipt, then add the second. Before any new result, rollback can restore both paused snapshots together. After new commits, freeze new claims, drain or fence leases and reconcile accepted results first. Never resume stale cursors against active pooled jobs.

## Capacity and operating limits

Treat the inputs below as hypotheses. Charge active time, queueing, retries and power explicitly. Do not apply a utilization haircut for downtime already included in a measured rate. Test the heavy cases, including city survey cells, on each hardware class.

* An end-to-end worker's daily supply is `available hours × 3600 / wall seconds per save`. With fixed ownership and homogeneous jobs, continuous coverage cannot outrun the slowest share. For a 2:1 split this is `min(1.5 × host, 3 × helper)` after priority work. Independent saved files can be ahead of that frontier.
* A remote public pipeline with geometry capacity G, inference capacity Q and selected fraction f contributes at most `min(G, Q/f)` when f is positive. At zero fraction, geometry is the limit. Benchmark network, validation and storage separately. Count only independent capacity. A shared GPU or bandwidth bottleneck cannot be counted twice.
* The planner applies usable yield before the validation cap. With accepted daily output C and refresh fraction r per year, `N(t+1) = N(t) + C − r × N(t)/365` until the goal is reached. The sustainable ceiling is `365 × C / r` for positive r. This assumes one full tile-equivalent per refresh and constant work rates. Real partial updates may cost less. A flood of source changes can cost more.
* Track installed bytes separately from worker databases. Budget for source mirrors, two manifest generations, candidate staging, cache, backups and free-space reserve. Keep the existing 80 GiB worker stop threshold. Production planning should use a stratified estimate by region type, with p95 for bursts.
* Track incremental kWh per thousand accepted jobs using measured idle and active wall power. Per-stage energy is `(active watts − idle watts) × active hours / 1000`. Add storage and network costs separately. Set per-site daily limits. Reduce claim rates when sources throttle, QA queues grow or free space falls. Suspend new frontier work before dropping critical repairs.

Initial operating targets should include zero duplicate acceptances, zero private jobs outside the trusted pool, no unresolved seam failures in a candidate and an alarm if projected maintenance exceeds 80% of sustainable output. Track critical changes separately from routine refresh. For each stage report oldest eligible job, expiry rate, retry rate, accepted jobs per hour, average and p95 bytes, GPU wait and failure classes. Store aggregated metrics without user or route identifiers.

## Run the offline planner

Use Python 3.9 or newer. From a checkout run the following with a new output path. No external data or extra packages are necessary for the basic model.

```sh
python3 -B -m scripts.world_tiles.planner --out /private/atlas-plan.html
```

For the map, use a Python environment with NumPy and Rasterio and supply Natural Earth 1:10m [land](https://www.naturalearthdata.com/downloads/10m-physical-vectors/10m-land/) and [road](https://www.naturalearthdata.com/downloads/10m-cultural-vectors/roads/) GeoJSON. The reference files are [land](https://github.com/nvkelso/natural-earth-vector/blob/v5.1.1/geojson/ne_10m_land.geojson) and [roads](https://github.com/nvkelso/natural-earth-vector/blob/v5.1.1/geojson/ne_10m_roads.geojson) at the v5.1.1 repository tag. Both files are read locally. The two optional calibration arguments are independent.

```sh
scripts/heavy -- python3 -B -m scripts.world_tiles.planner \
  --land /data/ne_10m_land.geojson --roads /data/ne_10m_roads.geojson \
  --atlas /private/Atlas --demand /private/visits.json --out /private/atlas-calibrated.html
```

Each layer is transformed to Web Mercator and rasterized with all touched cells at 16,384², once for land and once for features classified Road. Ferries are excluded. The reference run found **103,453,446** land cells and **1,562,438** road cells. The latter is a coarse scale illustration. It omits many streets, includes roads unsuitable for cycling and has no scenery margin. Neither count measures a rideable network. The overview aggregates each 64 × 64 block. Tooltips show counts for that block. The display crops high latitudes, while totals cover the supported grid.

The HTML is self-contained. Optional local inputs produce only aggregate byte statistics and a demand concentration curve. The planner makes no network requests, changes no worker settings and grants no access. Times exclude initial data acquisition, source preparation and rollout. A scenario that fits the compute budget can still fail the storage check.

### Reading a deadline

For a target T, daily refresh coefficient k and deadline D days, minimum daily accepted output is `ceil(T × k / (1 − (1 − k)^D))`. With no updates use `ceil(T/D)`. The planner also calculates the additional gross public geometry supply and total inference slots needed at the selected yield and task mix. Slots alone cannot overcome insufficient geometry, validation or storage. A zero vision fraction still needs a geometry pipeline. Include a safety margin above the mathematical minimum and validate sustained output under normal workloads.

As an example, refreshing 10% of the land estimate per year at a cost of one full rebuild per cell would need about 28,344 accepted updates per day just to stand still at full coverage. To reach it from zero in five years under the same assumptions would need about 72,028 accepted jobs per day. Lowering the cost of the fallback layer and reusing unchanged components has more leverage than generating the same detailed scene everywhere.
